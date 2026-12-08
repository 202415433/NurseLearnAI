# =============================================================================
# NurseLearn AI — Validation Phase 1.1 (Docker, Alembic réel, pgvector, tests)
# Usage (PowerShell, à la racine du dépôt) :  .\scripts\validate-phase1.1.ps1
#
# Ce script :
#   - ne supprime AUCUN volume ni aucune base existante ; EV-3 : il ne crée, ne modifie ni ne supprime RIEN
#     sur le cluster PostgreSQL applicatif (lectures seulement) et ne le redémarre pas ; les bases jetables,
#     le cycle Alembic, les tests et le test de persistance s'exécutent sur des PostgreSQL de TEST jetables
#     (conteneurs et volume étiquetés « nurselearn.isolated-tests », supprimés en fin de passage) ;
#   - crée .env à partir de .env.example avec des secrets aléatoires si .env
#     n'existe pas (un .env existant n'est jamais modifié) ;
#   - n'affiche jamais la valeur d'un secret ;
#   - écrit son journal dans docs\validation-logs\phase1.1-<date>.log
# =============================================================================
$ErrorActionPreference = "Continue"
. "$PSScriptRoot\nl-isolated-postgres.ps1"   # EV-3 : cluster PostgreSQL de test jetable (suites privilégiées)
# Sortie des outils (node, docker) lue en UTF-8 : évite les accents illisibles dans le journal.
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$root = (Get-Location).Path
if (-not (Test-Path "$root\infra\docker-compose.yml")) { Write-Error "Lancer depuis la racine du dépôt."; exit 2 }

$logDir = Join-Path $root "docs\validation-logs"
New-Item -ItemType Directory -Force $logDir | Out-Null
$log = Join-Path $logDir ("phase1.1-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
$results = [ordered]@{}
$secrets = @()

function Mask([string]$text) {
    foreach ($s in $script:secrets) { if ($s -and $s.Length -ge 6) { $text = $text.Replace($s, "***") } }
    return $text
}
function Log([string]$msg) {
    $line = Mask $msg
    Write-Host $line
    Add-Content -Path $script:log -Value $line -Encoding UTF8
}
function Run([string]$title, [scriptblock]$cmd) {
    Log ""
    Log ">>> $title"
    $out = & $cmd 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
    foreach ($l in $out) { Log "    $l" }
    Log "    [code retour : $code]"
    return @{ Code = $code; Out = ($out -join "`n") }
}
function Result([string]$name, [bool]$ok, [string]$detail = "") {
    $script:results[$name] = @{ Ok = $ok; Detail = $detail }
    $tag = if ($ok) { "PASS" } else { "FAIL" }
    Log "    => [$tag] $name $detail"
}

Log "NurseLearn AI — validation Phase 1.1 — $(Get-Date -Format o)"
Log "Machine : $env:COMPUTERNAME — PowerShell $($PSVersionTable.PSVersion) — dossier $root"
$gitRev = (git rev-parse --short HEAD 2>$null); $gitBranch = (git branch --show-current 2>$null)
Log "Git : branche $gitBranch, commit $gitRev"

# -----------------------------------------------------------------------------
# 1. Docker Desktop
# -----------------------------------------------------------------------------
$r = Run "Docker : version client/serveur" { docker version --format "client {{.Client.Version}} / serveur {{.Server.Version}} ({{.Server.Os}})" }
Result "docker_desktop" ($r.Code -eq 0) $r.Out
if ($r.Code -ne 0) { Log "Docker Desktop ne répond pas : démarrez-le puis relancez le script."; exit 1 }
$r = Run "Docker Compose : version" { docker compose version }
Result "docker_compose" ($r.Code -eq 0)

# -----------------------------------------------------------------------------
# 2. Fichier .env (créé avec des secrets aléatoires s'il n'existe pas)
# -----------------------------------------------------------------------------
function NewSecret([int]$n = 32) {
    $bytes = New-Object byte[] $n
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    return ([Convert]::ToBase64String($bytes) -replace '[^A-Za-z0-9]', '').Substring(0, [Math]::Min(32, $n))
}
if (-not (Test-Path "$root\.env")) {
    $pg = NewSecret; $rd = NewSecret; $s3 = NewSecret; $jwt = NewSecret 64; $fk = NewSecret
    $lines = Get-Content "$root\.env.example" | ForEach-Object {
        switch -Regex ($_) {
            '^POSTGRES_PASSWORD=' { "POSTGRES_PASSWORD=$pg"; break }
            '^DATABASE_URL='      { $_.Replace("change-me", $pg); break }
            '^REDIS_PASSWORD='    { "REDIS_PASSWORD=$rd"; break }
            '^REDIS_URL='         { $_.Replace("change-me", $rd); break }
            '^S3_SECRET_KEY='     { "S3_SECRET_KEY=$s3"; break }
            '^JWT_SIGNING_KEY='   { "JWT_SIGNING_KEY=$jwt"; break }
            '^FIELD_ENCRYPTION_KEY=' { "FIELD_ENCRYPTION_KEY=$fk"; break }
            default { $_ }
        }
    }
    [System.IO.File]::WriteAllLines("$root\.env", $lines)
    Log ".env créé à partir de .env.example avec des secrets aléatoires (non affichés)."
} else {
    Log ".env existant conservé tel quel."
}
$envVars = @{}
Get-Content "$root\.env" | Where-Object { $_ -match '^\s*[A-Z0-9_]+=' } | ForEach-Object {
    $k, $v = $_ -split '=', 2; $envVars[$k.Trim()] = $v.Trim()
}
foreach ($k in $envVars.Keys) {
    if ($k -match 'PASSWORD|SECRET|SIGNING|ENCRYPTION|API_KEY|TOKEN' -or $k -in @('DATABASE_URL','REDIS_URL')) {
        if ($envVars[$k]) { $script:secrets += $envVars[$k] }
    }
}

$required = 'POSTGRES_DB','POSTGRES_USER','POSTGRES_PASSWORD','REDIS_PASSWORD','S3_ACCESS_KEY','S3_SECRET_KEY','DATABASE_URL','JWT_SIGNING_KEY'
$missing = $required | Where-Object { -not $envVars[$_] }
$weak = $required | Where-Object { $envVars[$_] -match 'change-me' }
Log ("Variables requises présentes : " + ($required.Count - $missing.Count) + "/" + $required.Count)
Result "env_variables" (($missing.Count -eq 0) -and ($weak.Count -eq 0)) ("manquantes: " + ($missing -join ',') + " ; valeurs par défaut: " + ($weak -join ','))
$paymentsOff = ($envVars['PAYMENTS_ENABLED'] -eq 'false') -and (-not $envVars['STRIPE_SECRET_KEY'])
Result "paiements_desactives" $paymentsOff
$llmOff = ($envVars['LLM_PROVIDER'] -eq 'disabled') -and (-not $envVars['LLM_API_KEY'])
Result "aucune_cle_ia_payante" $llmOff

$compose = @("compose", "-f", "infra/docker-compose.yml", "--env-file", ".env")
$PGU = $envVars['POSTGRES_USER']; $PGD = $envVars['POSTGRES_DB']
if ($envVars['POSTGRES_PORT'] -eq '5432') {
    Log "Attention : POSTGRES_PORT=5432 dans .env. Ce port est souvent occupé ou réservé sous Windows ; 55432 est recommandé."
}

# -----------------------------------------------------------------------------
# 3. Démarrage et santé des services
# -----------------------------------------------------------------------------
$r = Run "docker compose config" { docker @compose config -q }
Result "compose_config" ($r.Code -eq 0)
$r = Run "docker compose up -d" { docker @compose up -d }
Result "compose_up" ($r.Code -eq 0)
if ($r.Code -ne 0) { Log "Échec du démarrage : voir les erreurs ci-dessus (téléchargement d'image, port occupé...)." }
if ($r.Out -match "ports are not available") {
    Log "Port hôte refusé par Windows. Dans .env, utilisez par exemple POSTGRES_PORT=55432 et le même port dans DATABASE_URL,"
    Log "puis relancez le script. Plages réservées par Windows : netsh interface ipv4 show excludedportrange protocol=tcp"
}

Log "Attente des health checks (max 120 s)..."
$deadline = (Get-Date).AddSeconds(120)
do {
    Start-Sleep -Seconds 3
    $pgH = docker inspect -f "{{.State.Health.Status}}" (docker @compose ps -q postgres) 2>$null
    $rdH = docker inspect -f "{{.State.Health.Status}}" (docker @compose ps -q redis) 2>$null
    $s3H = docker inspect -f "{{.State.Health.Status}}" (docker @compose ps -q s3) 2>$null
} while ((($pgH -ne "healthy") -or ($rdH -ne "healthy") -or ($s3H -ne "healthy")) -and ((Get-Date) -lt $deadline))
Run "docker compose ps" { docker @compose ps --format "table {{.Service}}\t{{.State}}\t{{.Status}}\t{{.Image}}" } | Out-Null
Result "postgres_healthy" ($pgH -eq "healthy") $pgH
Result "redis_healthy" ($rdH -eq "healthy") $rdH
Result "s3_healthy" ($s3H -eq "healthy") $s3H
foreach ($svc in 's3','mailpit') {
    $st = docker inspect -f "{{.State.Status}}" (docker @compose ps -q $svc) 2>$null
    Result "${svc}_running" ($st -eq "running") $st
}
try { $m = Invoke-WebRequest -UseBasicParsing -TimeoutSec 10 http://localhost:9000/health; Result "s3_health_http" ($m.StatusCode -eq 200) } catch { Result "s3_health_http" $false $_.Exception.Message }
try { $m = Invoke-WebRequest -UseBasicParsing -TimeoutSec 10 http://localhost:8025/livez; Result "mailpit_http" ($m.StatusCode -eq 200) } catch { Result "mailpit_http" $false $_.Exception.Message }
$r = Run "Redis : PING authentifié" { docker @compose exec -T -e REDISCLI_AUTH=$($envVars['REDIS_PASSWORD']) redis redis-cli ping }
Result "redis_ping" ($r.Out -match "PONG")

# -----------------------------------------------------------------------------
# 3 bis. EV-3 : inventaire et empreintes AVANT (cluster applicatif en LECTURE SEULE)
# -----------------------------------------------------------------------------
$PGDB = $PGD
$APIPW = $envVars['API_DB_PASSWORD']; $SCANPW = $envVars['MEDIA_SCANNER_DB_PASSWORD']
function RoPsql([string]$sql) { (docker @compose exec -T postgres psql -U $PGU -d $PGDB -X -q -At -c $sql 2>&1 | ForEach-Object { "$_" }) -join " " }
function LoginAs([string]$role, [string]$pw) { ((docker @compose exec -T -e "PGPASSWORD=$pw" postgres psql -h 127.0.0.1 -U $role -d $PGDB -X -q -At -c "SELECT current_user" 2>&1) | Out-String).Trim() }
# Empreintes md5 des comptes (attributs, appartenances, réglages, vérificateurs), propriétaires et ACL : gardées en
# mémoire, jamais affichées ni journalisées.
function Snap { @(docker @compose exec -T postgres psql -U $PGU -d $PGDB -X -q -At -v ON_ERROR_STOP=1 -f /database/checks/app_roles_snapshot.sql 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^(role:|proprietaires_et_acl\|)' }) }
function S3Inventory { $o = (docker @compose run --rm --no-deps -T s3-init python -m app.ops.s3_provision --inventory 2>&1 | ForEach-Object { "$_" }); try { (($o | Where-Object { $_ -match '^\s*\{' } | Select-Object -Last 1) | ConvertFrom-Json) } catch { $null } }
function WorkerCheck { try { ((docker @compose --profile media exec -T media-worker python -m app.workers.media_scan --self-check 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^\s*\{' } | Select-Object -Last 1) | ConvertFrom-Json) } catch { $null } }
$COUNTS = "SELECT (SELECT count(*) FROM users) || ' ' || (SELECT count(*) FROM user_roles) || ' ' || (SELECT count(*) FROM organizations) || ' ' || (SELECT count(*) FROM programs) || ' ' || (SELECT count(*) FROM lesson_versions) || ' ' || (SELECT count(*) FROM program_releases) || ' ' || (SELECT count(*) FROM media_assets) || ' ' || (SELECT count(*) FROM enrollments) || ' ' || (SELECT count(*) FROM learning_events) || ' ' || (SELECT count(*) FROM audit_logs) || ' ' || (SELECT count(*) FROM medical_references) || ' ' || (SELECT count(*) FROM editorial_decisions)"
$EVAL = @('questions', 'answers', 'question_references', 'quizzes', 'quiz_questions', 'exam_attempts', 'attempt_responses',
    'competencies', 'competency_scopes', 'learning_objectives', 'objective_competencies', 'competency_assessments',
    'quiz_versions', 'module_version_quizzes', 'question_safety_retractions', 'attempt_status_events', 'question_objectives')
$EVALSQL = "SELECT " + (($EVAL | ForEach-Object { "(SELECT count(*) FROM $_)" }) -join " || ' ' || ")
$EVALZERO = (($EVAL | ForEach-Object { "0" }) -join " ")
$left = @(Remove-NlIsolatedLeftovers)
if ($left.Count) { Log "Conteneurs de test jetables d'un passage antérieur supprimés (étiquette et nom vérifiés) : $($left -join ', ')" }
Log ""; Log ">>> EV-3 : inventaire et empreintes AVANT (lecture seule du cluster applicatif)"
$volsBefore = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" } | Sort-Object)
$countsBefore = RoPsql $COUNTS
$revBefore = RoPsql "SELECT version_num FROM alembic_version"
$evalBefore = RoPsql $EVALSQL
$invBefore = S3Inventory
$snapBefore = Snap
$workerBefore = WorkerCheck
Log "    volumes : $($volsBefore -join ', ')"
Log "    base = $countsBefore ; révision = $revBefore ; 17 tables d'évaluation = [$evalBefore]"
Log "    objets S3 : $(if ($invBefore) { $invBefore | ConvertTo-Json -Compress } else { 'illisible' })"
Result "empreintes_comptes_relevees_avant" ($snapBefore.Count -gt 0) "$($snapBefore.Count) éléments (valeurs non affichées)"
Result "connexions_de_service_avant" ((LoginAs "nl_api" $APIPW) -eq "nl_api" -and (LoginAs "nl_media_scanner" $SCANPW) -eq "nl_media_scanner") "nl_api, nl_media_scanner (mots de passe de .env)"
Result "worker_antivirus_fonctionnel_avant" ($workerBefore -and "$($workerBefore.signature_version)" -match '^\d+$' -and $workerBefore.identity[0] -eq 'nl_media_scanner') "identité=$(if ($workerBefore) { $workerBefore.identity[0] }) signatures=$(if ($workerBefore) { $workerBefore.signature_version })"

# -----------------------------------------------------------------------------
# 4. PostgreSQL : connexion, pgvector, persistance
# -----------------------------------------------------------------------------
function Psql([string]$db, [string]$sql) { docker @compose exec -T postgres psql -v ON_ERROR_STOP=1 -U $PGU -d $db -Atc $sql }
$r = Run "PostgreSQL : connexion et version" { Psql $PGD "SELECT version()" }
Result "postgres_connexion" ($r.Code -eq 0)
$r = Run "pgvector disponible" { Psql $PGD "SELECT default_version FROM pg_available_extensions WHERE name='vector'" }
Result "pgvector_disponible" ($r.Code -eq 0 -and $r.Out.Trim() -ne "") $r.Out

# Persistance (EV-3) : sur un PostgreSQL de TEST jetable (même image pgvector/pgvector:pg16) dont le stockage est
# un volume Docker de test étiqueté ; le PostgreSQL applicatif n'est ni modifié ni redémarré. Données synthétiques,
# redémarrage RÉEL du conteneur de test (nouveau démarrage du serveur prouvé par pg_postmaster_start_time), relecture,
# puis suppression du seul conteneur et du seul volume créés ici (étiquette et nom exact vérifiés).
function Remove-PersistTest([string]$name, [string]$label) {
    if ($name -notmatch '^nl-tests-pgpersist-\d{14}-[0-9a-f]{6}$' -or $name -ne "nl-tests-pgpersist-$label") { return $false }
    if ((Get-NlIsolatedLabel $name) -eq $label) { docker rm -f $name 2>&1 | Out-Null }
    $vl = ""; try { $vl = [string]((docker volume inspect --format '{{json .Labels}}' $name 2>$null | Out-String) | ConvertFrom-Json).'nurselearn.isolated-tests' } catch { }
    if ($vl -eq $label) { docker volume rm $name 2>&1 | Out-Null }
    # Comparaison EXACTE des noms en PowerShell (le filtre « name » de docker volume ls n'accepte pas d'ancres).
    $c = @(docker ps -a --format '{{.Names}}' 2>$null | Where-Object { "$_".Trim() -eq $name }).Count
    $v = @(docker volume ls --format '{{.Name}}' 2>$null | Where-Object { "$_".Trim() -eq $name }).Count
    return ($c -eq 0 -and $v -eq 0)
}
foreach ($n in @(docker ps -a --filter "label=nurselearn.isolated-tests" --format '{{.Names}}' 2>$null) + @(docker volume ls --filter "label=nurselearn.isolated-tests" --format '{{.Name}}' 2>$null)) {
    $n = "$n".Trim(); if ($n -match '^nl-tests-pgpersist-(\d{14}-[0-9a-f]{6})$') { if (Remove-PersistTest $n $Matches[1]) { Log "Reste d'un test de persistance antérieur supprimé (étiquette et nom vérifiés) : $n" } }
}
$pLabel = "{0}-{1}" -f (Get-Date -Format "yyyyMMddHHmmss"), (New-NlRandomHex 3)
$pName = "nl-tests-pgpersist-$pLabel"; $pPw = New-NlRandomHex 24; $script:secrets += $pPw
$appSys = RoPsql "SELECT system_identifier FROM pg_control_system()"
function PPsql([string]$db, [string]$sql) { (docker exec -e "PGPASSWORD=$pPw" $pName psql -h 127.0.0.1 -U nl_test_admin -d $db -X -q -At -v ON_ERROR_STOP=1 -c $sql 2>&1 | Out-String).Trim() }
function PWait { for ($i = 0; $i -lt 60; $i++) { if ((PPsql "postgres" "SELECT 1") -eq "1") { return $true }; Start-Sleep -Seconds 2 }; return $false }
docker volume create --label "nurselearn.isolated-tests=$pLabel" $pName 2>&1 | Out-Null
docker run -d --name $pName --label "nurselearn.isolated-tests=$pLabel" --network none --memory 512m `
    -v "${pName}:/var/lib/postgresql/data" -e POSTGRES_USER=nl_test_admin -e "POSTGRES_PASSWORD=$pPw" -e POSTGRES_DB=postgres `
    pgvector/pgvector:pg16 2>&1 | Out-Null
$pReady = PWait
$pSys = PPsql "postgres" "SELECT system_identifier FROM pg_control_system()"
# Garde de destination AVANT toute écriture : conteneur et volume de test portant l'étiquette de ce passage,
# identifiant système différent de celui du cluster applicatif.
$pIsolated = ($pReady -and $appSys -match '^\d+$' -and $pSys -match '^\d+$' -and $pSys -ne $appSys -and (Get-NlIsolatedLabel $pName) -eq $pLabel)
Result "persistance_destination_isolee" $pIsolated "$pName ; identifiant système différent de la pile : $($pSys -ne $appSys)"
$stamp = [guid]::NewGuid().ToString()
$pStart1 = ""; $pStart2 = ""; $pRead = ""; $pVec = ""; $pSys2 = ""
if ($pIsolated) {
    PPsql "postgres" "CREATE DATABASE nl_validation_persist" | Out-Null
    PPsql "nl_validation_persist" "CREATE EXTENSION IF NOT EXISTS vector; CREATE TABLE t(v text, e vector(3)); INSERT INTO t VALUES ('$stamp', '[1,2,3]'); CHECKPOINT" | Out-Null
    $pStart1 = PPsql "postgres" "SELECT pg_postmaster_start_time()"
    Run "Persistance : redémarrage réel du PostgreSQL de TEST (le PostgreSQL applicatif n'est pas redémarré)" { docker restart $pName } | Out-Null
    if (PWait) {
        $pStart2 = PPsql "postgres" "SELECT pg_postmaster_start_time()"
        $pSys2 = PPsql "postgres" "SELECT system_identifier FROM pg_control_system()"
        $pRead = PPsql "nl_validation_persist" "SELECT v FROM t"
        $pVec = PPsql "nl_validation_persist" "SELECT e::text FROM t"
    }
}
Log "    démarrage du serveur de test : avant=$pStart1 après=$pStart2 ; stockage identique : $($pSys2 -eq $pSys)"
Result "persistance_redemarrage_reel" ($pStart1 -and $pStart2 -and $pStart1 -ne $pStart2 -and $pSys2 -eq $pSys) "nouveau démarrage du serveur de test, même stockage"
Result "volume_persistance" ($pRead -eq $stamp -and $pVec -eq "[1,2,3]") "donnée synthétique et vecteur relus après redémarrage"
Result "persistance_ressources_de_test_supprimees" (Remove-PersistTest $pName $pLabel) "$pName (conteneur et volume de test)"
$r = Run "Volumes nommés" { docker volume ls --filter "name=nurselearn_" --format "{{.Name}}" }
Result "volumes_nommes" (($r.Out -match "pgdata") -and ($r.Out -match "redisdata") -and ($r.Out -match "s3data"))

# -----------------------------------------------------------------------------
# 5. Alembic RÉEL + pgvector sur une base jetable
# -----------------------------------------------------------------------------
$net = "nurselearn_default"
# EV-3 : le cycle Alembic (rôles de cluster) et les tests s'exécutent sur un PostgreSQL de TEST JETABLE.
$iso = Start-NlIsolatedPostgres -Root $root -AppPgUser $PGU -AppPgDb $PGD -Network $net
Result "cluster_de_test_isole_pret" $iso.Ok "$($iso.Name) $($iso.Error)"
Invoke-NlIsolatedPsql $iso "CREATE DATABASE nl_validation_alembic" | Out-Null
$dbUrl = "postgresql+psycopg://$($iso.User):$($iso.Password)@$($iso.Host):5432/nl_validation_alembic"
# Garde de destination (testing/nl_test_isolation.py) exécutée dans le conteneur AVANT chaque commande Alembic :
# marqueur, jeton, identifiant système, base applicative interdite, DATABASE_URL vers une destination vérifiée.
$guardEnv = @(); $e = Get-NlIsolatedEnv $iso "nl_validation_alembic"
for ($k = 0; $k -lt $e.Count; $k += 2) { if ($e[$k + 1] -notmatch '^DATABASE_URL=') { $guardEnv += @($e[$k], $e[$k + 1]) } }
$py = "python:3.12-slim"
# Guillemets simples uniquement : PowerShell 5.1 transmet mal les guillemets doubles imbriqués.
$pipAlembic = "pip install -q --disable-pip-version-check --root-user-action=ignore 'alembic>=1.13,<2' 'sqlalchemy>=2.0,<3' 'psycopg[binary]>=3.2,<4'"
function Alembic([string]$args_) {
    docker run --rm --network $net -v "${root}:/repo" -w /repo/services/api @guardEnv -e DATABASE_URL=$dbUrl -e PYTHONDONTWRITEBYTECODE=1 $py sh -c "$pipAlembic && python /repo/testing/nl_test_isolation.py && alembic $args_"
}
function IsoFile([string]$path) { Get-Content -Raw -Encoding UTF8 $path | docker exec -i -e "PGPASSWORD=$($iso.Password)" $iso.Name psql -h 127.0.0.1 -v ON_ERROR_STOP=1 -q -U $iso.User -d nl_validation_alembic -f - }
function Verify([string]$file) { IsoFile "$root\database\checks\$file" }

$r = Run "Garde de destination : cluster de test jetable" { docker run --rm --network $net -v "${root}:/repo" -w /repo @guardEnv -e DATABASE_URL=$dbUrl -e PYTHONDONTWRITEBYTECODE=1 $py sh -c "pip install -q --disable-pip-version-check --root-user-action=ignore 'psycopg[binary]>=3.2,<4' && python testing/nl_test_isolation.py" }
Result "garde_destination_avant_mutation" ($iso.Ok -and $r.Code -eq 0 -and $r.Out -match "ISOLATION PROUV") ($r.Out -split "`n" | Select-String "ISOLATION|REFUS" | Select-Object -Last 1)
# Preuve négative : la même garde, pointée vers le PostgreSQL de la pile avec un faux jeton, refuse (code 3)
# AVANT toute instruction ; les empreintes des comptes doivent rester identiques.
$fake = New-NlRandomHex 32
$r = Run "Garde de destination : refus du cluster applicatif (faux jeton)" { docker run --rm --network $net -v "${root}:/repo" -w /repo -e "NL_TEST_CLUSTER_TOKEN=$fake" -e NL_TEST_PGHOST=postgres -e NL_TEST_PGPORT=5432 -e "NL_TEST_PGUSER=$PGU" -e "NL_TEST_FORBIDDEN_DATABASE=$PGD" -e PYTHONDONTWRITEBYTECODE=1 $py sh -c "pip install -q --disable-pip-version-check --root-user-action=ignore 'psycopg[binary]>=3.2,<4' && python testing/nl_test_isolation.py" }
Result "garde_refuse_le_cluster_applicatif" ($r.Code -eq 3 -and $r.Out -match "REFUS") ($r.Out -split "`n" | Select-String "REFUS" | Select-Object -Last 1)
Result "comptes_inchanges_apres_refus" (@(Compare-Object $snapBefore (Snap)).Count -eq 0) "empreintes comparées en mémoire"
$r = Run "Alembic : upgrade head" { Alembic "upgrade head && alembic current" }
# Tête attendue lue dans le dépôt (dernière révision de services/api/alembic/versions) : le contrôle historique
# visait « 0003_business_rules », tête de la Phase 1.1, devenue obsolète depuis.
$headRev = (Get-ChildItem "$root\services\api\alembic\versions" -Filter "0*.py" | Sort-Object Name | Select-Object -Last 1).BaseName
$upOk = ($r.Code -eq 0 -and $headRev -and $r.Out -match ([regex]::Escape($headRev) + " \(head\)"))
Log "    tête attendue : $headRev"
Result "alembic_upgrade_head" $upOk
$r = Run "Vérification de la tête (verify_head.sql : tables, FK, index, déclencheurs, pgvector)" { Verify "verify_head.sql" }
Result "alembic_head_verifie" ($r.Code -eq 0) (($r.Out -split "`n" | Select-String "OK :") -join "")
$r = Run "Alembic : upgrade head (idempotence)" { Alembic "upgrade head && alembic current" }
Result "alembic_idempotent" ($r.Code -eq 0)
$r = Run "Données de référence appliquées deux fois" {
    IsoFile "$root\database\seeds\0001_reference_data.sql"
    IsoFile "$root\database\seeds\0001_reference_data.sql"
    Invoke-NlIsolatedPsql $iso "SELECT count(*) FROM professions" "nl_validation_alembic"
}
Result "seeds_idempotents" ($r.Code -eq 0 -and $r.Out.Trim().EndsWith("12"))
$r = Run "Alembic : downgrade base" { Alembic "downgrade base" }
# Un retour arrière n'a de valeur que si la montée a réellement eu lieu.
$downOk = ($upOk -and $r.Code -eq 0)
Result "alembic_downgrade_base" $downOk
$r = Run "Vérification base vide" { Verify "verify_base.sql" }
# Une base vide ne prouve rien si le retour arrière lui-même a échoué.
Result "alembic_base_vide" ($downOk -and $r.Code -eq 0)
$r = Run "Alembic : upgrade head (réapplication)" { Alembic "upgrade head" }
$r2 = Run "Vérification après réapplication" { Verify "verify_head.sql" }
Result "alembic_reapplication" ($r.Code -eq 0 -and $r2.Code -eq 0)

# -----------------------------------------------------------------------------
# 6. Suites de tests pytest contre le PostgreSQL + pgvector du compose
# -----------------------------------------------------------------------------
# EV-3 : suites privilégiées sur un PostgreSQL de TEST JETABLE (garde fail-closed testing/nl_test_isolation.py).
# Même cluster jetable que le cycle Alembic ; DATABASE_URL et NL_TEST_ADMIN_DATABASE_URL pointent vers lui (la garde
# les vérifie). Dépendances officielles du projet (services/api : pip install -e '.[dev]').
# Périmètre : schéma et règles métier (database/tests), migrations dont pgvector (test_migrations.py), tests unitaires
# de l'API (tests/unit). Les tests d'API sur services réels (tests/api : S3, ClamAV, Mailpit) relèvent de la chaîne
# 2.2.x (validate-phase2.2.4.ps1) ; ils ne sont pas lancés ici pour ne pas être comptés comme ignorés.
# nl_validation_alembic est à la tête (réapplication ci-dessus) : python -m app.seed y définit les mots de passe de
# TEST de nl_api et nl_media_scanner dans le cluster jetable (comme l'étape de tests de 2.3.1).
$isoEnv = Get-NlIsolatedEnv $iso "nl_validation_alembic"
$r = Run "pytest : schéma, règles métier, migrations (pgvector inclus), tests unitaires de l'API" {
    docker run --rm --network $net -v "${root}:/repo" -w /repo @isoEnv `
        -e PYTHONDONTWRITEBYTECODE=1 -e DEBIAN_FRONTEND=noninteractive $py sh -c "apt-get update -qq >/dev/null && apt-get install -y -qq postgresql-client >/dev/null && cd services/api && pip install -q --retries 10 --timeout 120 --disable-pip-version-check --root-user-action=ignore -e '.[dev]' && python /repo/testing/nl_test_isolation.py && python -m app.seed >/dev/null && cd /repo && python -m pytest -q -rs -p no:cacheprovider database/tests services/api/tests/test_migrations.py services/api/tests/unit"
}
Stop-NlIsolatedPostgres $iso
$passed = 0; if ($r.Out -match '(\d+) passed') { $passed = [int]$Matches[1] }
Result "pytest_base_de_donnees" ($r.Code -eq 0 -and $passed -ge 331) ("$passed réussis (minimum attendu 331) ; " + (($r.Out -split "`n" | Select-String "passed|failed|skipped|error") -join " "))
Result "pgvector_test_non_ignore" (($r.Code -eq 0) -and ($r.Out -match "passed") -and -not ($r.Out -match "skipped"))
$isoLeft = @(docker ps -a --format '{{.Names}}' 2>$null | Where-Object { "$_".Trim() -eq $iso.Name }).Count
Result "cluster_de_test_supprime" ($iso.Name -and $isoLeft -eq 0) $iso.Name

# Design system (si Node.js est installé sur le poste)
if (Get-Command node -ErrorAction SilentlyContinue) {
    Push-Location "$root\packages\design-tokens"
    $r = Run "Design system : contrastes WCAG" { node src/build.mjs; node --test "test/*.test.mjs" }
    Pop-Location
    Result "design_tokens" ($r.Code -eq 0) (($r.Out -split "`n" | Select-String "^# (pass|fail)") -join " ")
} else { Log "Node.js absent : tests du design system non exécutés (couverts par la CI)." }

# -----------------------------------------------------------------------------
# 7. Absence de secrets dans les journaux des conteneurs
# -----------------------------------------------------------------------------
$logs = (docker @compose logs --no-color 2>&1 | Out-String)
$leaks = 0
foreach ($k in 'POSTGRES_PASSWORD','REDIS_PASSWORD','S3_SECRET_KEY','JWT_SIGNING_KEY') {
    $v = $envVars[$k]; if ($v -and $logs.Contains($v)) { $leaks++; Log "    secret $k trouvé dans les journaux" }
}
# Des journaux vides (services arrêtés) ne prouvent rien : le contrôle échoue alors.
Result "aucun_secret_dans_les_journaux" (($leaks -eq 0) -and ($logs.Length -gt 1024)) "($leaks fuite(s), $([int]($logs.Length/1024)) Ko analysés)"

# -----------------------------------------------------------------------------
# 8. EV-3 : intégrité et comptes APRÈS (cluster applicatif en LECTURE SEULE)
# -----------------------------------------------------------------------------
Log ""; Log ">>> EV-3 : intégrité et comptes APRÈS"
$volsAfter = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" })
$lostVols = @($volsBefore | Where-Object { $_ -notin $volsAfter })
Result "aucun_volume_supprime" ($volsBefore.Count -gt 0 -and $lostVols.Count -eq 0) "avant=$($volsBefore.Count) après=$($volsAfter.Count) disparus=$($lostVols -join ',')"
$countsAfter = RoPsql $COUNTS
$b = "$countsBefore" -split ' '; $a = "$countsAfter" -split ' '; $lost = 0
for ($i = 0; $i -lt $b.Count; $i++) { if ($a.Count -ne $b.Count -or [int64]$a[$i] -lt [int64]$b[$i]) { $lost++ } }
Result "aucune_donnee_perdue" ($b.Count -eq 12 -and $lost -eq 0) "avant=[$countsBefore] après=[$countsAfter]"
$invAfter = S3Inventory; $objLost = 0
if ($invBefore -and $invAfter) { foreach ($p in $invBefore.PSObject.Properties) { if ($p.Name -ne 'ok' -and [int]$invAfter.($p.Name) -lt [int]$p.Value) { $objLost++ } } } else { $objLost = -1 }
Result "aucun_objet_s3_perdu" ($objLost -eq 0) "avant=$($invBefore | ConvertTo-Json -Compress) après=$($invAfter | ConvertTo-Json -Compress)"
$revAfter = RoPsql "SELECT version_num FROM alembic_version"
Result "revision_alembic_inchangee" ($revBefore -and $revAfter -eq $revBefore) "$revBefore → $revAfter"
$evalAfter = RoPsql $EVALSQL
Result "tables_evaluation_inchangees" ($evalAfter -eq $evalBefore -and $evalAfter -eq $EVALZERO) "[$evalAfter]"
# `docker compose up -d` (section 3) peut relancer le conteneur `migrate` : app.seed redéfinit alors les mots de passe
# de nl_api et nl_media_scanner à partir de .env, ce qui RE-SALE leur vérificateur sans changer le mot de passe
# (provisionnement légitime, non modifié en 2.3.1). Tout autre écart échoue ; un vérificateur différent n'est admis
# que pour ces deux comptes ET si la connexion avec le mot de passe de .env réussit.
$snapEnd = Snap
$diffKeys = @(Compare-Object $snapBefore $snapEnd | ForEach-Object { ($_.InputObject -split '\|')[0] } | Sort-Object -Unique)
$loginOk = @{ "role:nl_api:verificateur" = ((LoginAs "nl_api" $APIPW) -eq "nl_api"); "role:nl_media_scanner:verificateur" = ((LoginAs "nl_media_scanner" $SCANPW) -eq "nl_media_scanner") }
$resalted = @($diffKeys | Where-Object { $loginOk.ContainsKey($_) -and $loginOk[$_] })
$unexpected = @($diffKeys | Where-Object { $_ -notin $resalted })
Result "comptes_applicatifs_inchanges_fin_de_passage" ($snapBefore.Count -gt 0 -and $snapEnd.Count -eq $snapBefore.Count -and $unexpected.Count -eq 0) "$($snapBefore.Count) éléments ; écarts inattendus : $(if ($unexpected.Count) { $unexpected -join ', ' } else { 'aucun' }) ; vérificateurs re-salés par le provisionnement, mot de passe inchangé (connexion vérifiée) : $(if ($resalted.Count) { $resalted -join ', ' } else { 'aucun' })"
Result "connexions_de_service_apres" ($loginOk["role:nl_api:verificateur"] -and $loginOk["role:nl_media_scanner:verificateur"]) "nl_api, nl_media_scanner"
$workerAfter = WorkerCheck
Result "worker_antivirus_fonctionnel_apres" ($workerAfter -and "$($workerAfter.signature_version)" -match '^\d+$' -and $workerAfter.identity[0] -eq 'nl_media_scanner') "identité=$(if ($workerAfter) { $workerAfter.identity[0] }) signatures=$(if ($workerAfter) { $workerAfter.signature_version })"
$testLeft = @(docker ps -a --filter "label=nurselearn.isolated-tests" --format '{{.Names}}' 2>$null) + @(docker volume ls --filter "label=nurselearn.isolated-tests" --format '{{.Name}}' 2>$null)
Result "aucune_ressource_de_test_restante" (@($testLeft | Where-Object { "$_".Trim() }).Count -eq 0) "$($testLeft -join ', ')"

# -----------------------------------------------------------------------------
# Synthèse
# -----------------------------------------------------------------------------
Log ""
Log "================ SYNTHÈSE ================"
$fail = 0
foreach ($k in $results.Keys) {
    $tag = if ($results[$k].Ok) { "PASS" } else { "FAIL"; $fail++ }
    Log ("{0,-34} {1}" -f $k, $tag)
}
Log ("Total : {0} contrôles, {1} échec(s)" -f $results.Count, $fail)
Log "Journal : $log"
Log "Les services restent démarrés. Pour les arrêter sans perdre de données : docker compose -f infra/docker-compose.yml --env-file .env stop"
if ($fail -gt 0) { exit 1 } else { exit 0 }
