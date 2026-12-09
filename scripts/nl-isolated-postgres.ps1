# =============================================================================
# NurseLearn AI — Cluster PostgreSQL de TEST jetable pour les suites privilégiées (EV-3, Phase 2.3.1)
# À charger par « dot-sourcing » depuis un script de validation :  . "$PSScriptRoot\nl-isolated-postgres.ps1"
#
# Les suites database/tests et services/api/tests exécutent des migrations et des instructions de CLUSTER
# (CREATE/ALTER ROLE, mots de passe, attributs, appartenances). Elles ne visent JAMAIS le PostgreSQL de la pile :
#   - conteneur jetable `nl-tests-pg-<horodatage>` (même image que la pile : pgvector/pgvector:pg16, PostgreSQL 16
#     avec pgvector), étiquette `nurselearn.isolated-tests`, données en mémoire (--tmpfs), aucun volume, aucun port
#     publié, mémoire plafonnée ; joint au réseau de la pile seulement pour que les conteneurs de test l'atteignent
#     (Redis, RustFS et ClamAV de la pile restent utilisés par les tests qui en ont besoin) ;
#   - identifiants de test aléatoires propres au passage (administrateur, nl_api, nl_media_scanner) : aucun secret
#     réel de la base n'y entre ; données exclusivement synthétiques ;
#   - marqueur provisionné (testing/isolated_test_marker.sql) : jeton aléatoire + identifiant système ; la garde
#     testing/nl_test_isolation.py refuse toute destination sans ce marqueur, avec l'identifiant système du cluster
#     applicatif ou contenant la base applicative ;
#   - nettoyage : suppression du SEUL conteneur créé, après vérification de son nom ET de son étiquette.
# Aucune modification de Windows, de WSL ni de la configuration Docker ; jamais de prune ni de « down -v ».
# =============================================================================

function New-NlRandomHex([int]$Bytes = 24) {
    $b = New-Object byte[] $Bytes
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($b); $rng.Dispose()
    return (($b | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Start-NlIsolatedPostgres {
    param([string]$Root, [string]$AppPgUser, [string]$AppPgDb, [string]$Network = "nurselearn_default")
    $stamp = "{0}-{1}" -f (Get-Date -Format "yyyyMMddHHmmss"), (New-NlRandomHex 3)
    $iso = [pscustomobject]@{
        Name = "nl-tests-pg-$stamp"; Label = $stamp; Host = "nl-tests-pg-$stamp"; Port = "5432"; User = "nl_test_admin"
        Password = (New-NlRandomHex 24); ApiPassword = (New-NlRandomHex 24); ScannerPassword = (New-NlRandomHex 24)
        Token = (New-NlRandomHex 32); AppDb = $AppPgDb; AppSystemId = ""; SystemId = ""; Ok = $false; Error = ""
    }
    if (Get-Variable -Name secrets -Scope Script -ErrorAction SilentlyContinue) {
        $script:secrets += @($iso.Password, $iso.ApiPassword, $iso.ScannerPassword, $iso.Token)
    }
    $iso.AppSystemId = (docker compose exec -T postgres psql -U $AppPgUser -d $AppPgDb -X -q -At -c "SELECT system_identifier FROM pg_control_system()" 2>$null | Out-String).Trim()
    if ($iso.AppSystemId -notmatch '^\d+$') { $iso.Error = "identifiant système du cluster applicatif illisible"; return $iso }
    $null = docker run -d --name $iso.Name --label "nurselearn.isolated-tests=$stamp" --network $Network `
        --tmpfs "/var/lib/postgresql/data:rw,size=1536m" --memory 1536m --shm-size 256m `
        -e "POSTGRES_USER=$($iso.User)" -e "POSTGRES_PASSWORD=$($iso.Password)" -e POSTGRES_DB=postgres `
        pgvector/pgvector:pg16 -c fsync=off -c full_page_writes=off -c synchronous_commit=off -c shared_buffers=128MB -c max_connections=200 2>&1
    $ready = $false
    for ($i = 0; $i -lt 90; $i++) {
        $q = (docker exec -e "PGPASSWORD=$($iso.Password)" $iso.Name psql -h 127.0.0.1 -U $iso.User -d postgres -X -q -At -c "SELECT 1" 2>$null | Out-String).Trim()
        if ($q -eq "1") { $ready = $true; break }
        Start-Sleep -Seconds 2
    }
    if (-not $ready) { $iso.Error = "cluster de test non prêt après 180 s"; return $iso }
    $marker = Get-Content -Raw -Encoding UTF8 (Join-Path $Root "testing\isolated_test_marker.sql")
    $out = ($marker | docker exec -i -e "PGPASSWORD=$($iso.Password)" $iso.Name psql -h 127.0.0.1 -U $iso.User -d postgres -X -q -v ON_ERROR_STOP=1 -v "token=$($iso.Token)" -f - 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) { $iso.Error = "marqueur non provisionné : $($out.Trim())"; return $iso }
    $iso.SystemId = (docker exec -e "PGPASSWORD=$($iso.Password)" $iso.Name psql -h 127.0.0.1 -U $iso.User -d postgres -X -q -At -c "SELECT system_identifier FROM pg_control_system()" 2>$null | Out-String).Trim()
    if ($iso.SystemId -notmatch '^\d+$' -or $iso.SystemId -eq $iso.AppSystemId) { $iso.Error = "identifiant système du cluster de test invalide ou identique à celui de la pile"; return $iso }
    $iso.Ok = $true
    return $iso
}

# Étiquette lue en JSON : PowerShell 5.1 retire les guillemets doubles imbriqués des arguments natifs, un gabarit
# « index .Config.Labels "…" » serait donc mal transmis.
function Get-NlIsolatedLabel([string]$Name) {
    try { $labels = (docker inspect --format '{{json .Config.Labels}}' $Name 2>$null | Out-String) | ConvertFrom-Json } catch { return "" }
    if ($labels -and $labels.PSObject.Properties['nurselearn.isolated-tests']) { return [string]$labels.'nurselearn.isolated-tests' }
    return ""
}

function Stop-NlIsolatedPostgres($Iso) {
    if (-not $Iso -or -not $Iso.Name -or $Iso.Name -notmatch '^nl-tests-pg-\d{14}-[0-9a-f]{6}$') { return }
    $label = Get-NlIsolatedLabel $Iso.Name
    if ($label -and $label -eq $Iso.Label -and $Iso.Name -eq "nl-tests-pg-$label") { docker rm -f $Iso.Name 2>&1 | Out-Null }
}

# Conteneurs de test jetables laissés par un passage interrompu : supprimés SEULEMENT s'ils portent l'étiquette
# et le nom exact produits par Start-NlIsolatedPostgres (aucun autre conteneur, aucun volume).
function Remove-NlIsolatedLeftovers {
    $removed = @()
    foreach ($n in @(docker ps -a --filter "label=nurselearn.isolated-tests" --format '{{.Names}}' 2>$null)) {
        $n = "$n".Trim()
        if ($n -notmatch '^nl-tests-pg-\d{14}-[0-9a-f]{6}$') { continue }
        $label = Get-NlIsolatedLabel $n
        if ($label -and $n -eq "nl-tests-pg-$label") { docker rm -f $n 2>&1 | Out-Null; $removed += $n }
    }
    return $removed
}

function Invoke-NlIsolatedPsql($Iso, [string]$Sql, [string]$Db = "postgres") {
    return (docker exec -e "PGPASSWORD=$($Iso.Password)" $Iso.Name psql -h 127.0.0.1 -U $Iso.User -d $Db -X -q -At -c $Sql 2>&1 | Out-String).Trim()
}

# Variables d'environnement d'un conteneur de test : connexions vers le cluster jetable SEULEMENT, garde EV-3.
function Get-NlIsolatedEnv($Iso, [string]$Db) {
    $adm = "$($Iso.User):$($Iso.Password)@$($Iso.Host):5432/$Db"
    return @(
        "-e", "NL_TEST_CLUSTER_TOKEN=$($Iso.Token)", "-e", "NL_TEST_FORBIDDEN_SYSTEM_ID=$($Iso.AppSystemId)",
        "-e", "NL_TEST_FORBIDDEN_DATABASE=$($Iso.AppDb)",
        "-e", "NL_TEST_PGHOST=$($Iso.Host)", "-e", "NL_TEST_PGPORT=5432", "-e", "NL_TEST_PGUSER=$($Iso.User)", "-e", "PGPASSWORD=$($Iso.Password)",
        "-e", "DATABASE_URL=postgresql+asyncpg://$adm", "-e", "NL_TEST_ADMIN_DATABASE_URL=postgresql+psycopg://$adm",
        "-e", "API_DB_PASSWORD=$($Iso.ApiPassword)", "-e", "NL_TEST_API_PASSWORD=$($Iso.ApiPassword)",
        "-e", "MEDIA_SCANNER_DB_PASSWORD=$($Iso.ScannerPassword)", "-e", "NL_TEST_SCANNER_PASSWORD=$($Iso.ScannerPassword)"
    )
}

# URL applicative (nl_api, mot de passe de test) vers une base du cluster jetable.
function Get-NlIsolatedApiUrl($Iso, [string]$Db) { return "postgresql+asyncpg://nl_api:$($Iso.ApiPassword)@$($Iso.Host):5432/$Db" }
