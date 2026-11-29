# =============================================================================
# NurseLearn AI — Révocation ciblée des 8 médias fictifs restés en scan_failed (2.2.4, décision du 28/11)
# Usage (PowerShell, racine du dépôt C:\NurseLearnAI-git, pile Docker démarrée) :
#   powershell -ExecutionPolicy Bypass -File .\scripts\revoke-failed-fictive-media-2.2.4.ps1 -DryRun  # vérifications seules
#   powershell -ExecutionPolicy Bypass -File .\scripts\revoke-failed-fictive-media-2.2.4.ps1          # + révocation (taper REVOQUER)
#
# Logique et garde-fous : scripts/revoke_failed_fictive_media.py (liste FERMÉE de huit identifiants,
# provenance prouvée pour chacun, mécanisme officiel POST /api/v1/editorial/media/{id}/revoke, justification
# explicite, aucun verdict créé ni modifié, rien de supprimé). Ce script ajoute : l'inventaire RustFS avant
# et après (fichiers conservés), et la preuve que la réconciliation du worker ne consigne plus l'anomalie
# (aucun nouveau « media.reconcile_report » pendant trois cycles).
# Journal : docs\validation-logs\revoke-fictive-media-<date>.log (+ .json)
# =============================================================================
param([switch]$DryRun)
$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = New-Object System.Text.UTF8Encoding $false
$root = (Get-Location).Path
if (-not (Test-Path "$root\compose.yaml")) { Write-Error "Lancer depuis la racine du dépôt (C:\NurseLearnAI-git)."; exit 2 }
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logDir = Join-Path $root "docs\validation-logs"; New-Item -ItemType Directory -Force $logDir | Out-Null
$log = Join-Path $logDir "revoke-fictive-media-$stamp.log"
$results = [ordered]@{}
$secrets = @()
function Mask([string]$t) { foreach ($s in $script:secrets) { if ($s -and $s.Length -ge 6) { $t = $t.Replace($s, "***") } }; return $t }
function Log([string]$m) { $l = Mask $m; Write-Host $l; Add-Content -Path $script:log -Value $l -Encoding UTF8 }
function Result([string]$n, [bool]$ok, [string]$d = "") { $script:results[$n] = $ok; Log "    => [$(if ($ok) { 'PASS' } else { 'FAIL' })] $n $d" }
function Json([string]$raw) { try { return (($raw -split "`r?`n" | Where-Object { $_ -match '^\s*\{' } | Select-Object -Last 1) | ConvertFrom-Json) } catch { return $null } }
$envVars = @{}
Get-Content "$root\.env" | Where-Object { $_ -match '^\s*[A-Z0-9_]+=' } | ForEach-Object { $k, $v = $_ -split '=', 2; $envVars[$k.Trim()] = $v.Trim() }
foreach ($k in $envVars.Keys) { if ($k -match 'PASSWORD|SECRET|SIGNING|TOKEN|API_KEY' -and $envVars[$k]) { $script:secrets += $envVars[$k] } }
$PGU = if ($envVars['POSTGRES_USER']) { $envVars['POSTGRES_USER'] } else { "nurselearn" }
$PGDB = if ($envVars['POSTGRES_DB']) { $envVars['POSTGRES_DB'] } else { "nurselearn" }
$PGPW = $envVars['POSTGRES_PASSWORD']
function Psql([string]$sql) { (docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -At -c $sql 2>&1 | ForEach-Object { "$_" }) -join " " }
function Inventory { Json ((docker compose run --rm --no-deps -T s3-init python -m app.ops.s3_provision --inventory 2>&1 | ForEach-Object { "$_" }) -join "`n") }
function Revoke([string[]]$extra) {
    $args2 = ($extra -join " ")
    (docker run --rm --network nurselearn_default -v "${root}:/repo" -w /repo `
        -e API_URL=http://api:8000 -e "ADMIN_DSN=postgresql://${PGU}:${PGPW}@postgres:5432/${PGDB}" `
        -e "REDIS_URL=redis://:$($envVars['REDIS_PASSWORD'])@redis:6379/0" -e S3_ENDPOINT=http://s3:9000 `
        -e S3_UPLOADER_KEY=nl-api-uploader -e "S3_UPLOADER_SECRET=$($envVars['S3_API_SECRET_KEY'])" `
        -e QUARANTINE_BUCKET=nl-media-quarantine -e FIXTURES_DIR=/tmp -e PYTHONDONTWRITEBYTECODE=1 `
        python:3.12-slim sh -c "pip install -q --disable-pip-version-check --root-user-action=ignore -e services/api >/dev/null 2>&1 && python scripts/revoke_failed_fictive_media.py $args2" 2>&1 | Out-String)
}

Log "NurseLearn AI — révocation ciblée des médias fictifs en scan_failed — $(Get-Date -Format o)$(if ($DryRun) { ' (vérifications seules)' })"
$st = (docker compose --profile media ps --format '{{.Service}}={{.State}}/{{.Health}}' 2>&1 | Out-String)
Result "api_et_worker_sains" ($st -match 'api=running/healthy' -and $st -match 'media-worker=running/healthy') ""

Log ""; Log ">>> Vérification de la provenance (lecture seule)"
$raw = Revoke @("--dry-run")
$dry = Json $raw
if ($dry) {
    foreach ($m in $dry.media) { Log ("    {0} {1,-9} {2,-28} tentatives={3} analyses={4} {5}" -f $m.id, $m.kind, $m.etablissement, $m.tentatives, $m.evenements_antivirus, $(if ($m.conforme) { "conforme" } else { "ÉCARTS : " + ($m.ecarts -join ", ") })) }
    if ($dry.absents.Count) { Log "    absents : $($dry.absents -join ', ')" }
    Log "    médias en anomalie (tentatives épuisées) : $($dry.exhausted_before) ; liste fermée : $($dry.allowlist)"
} else { Log "    $(($raw -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 4) -join ' | ')" }
Result "huit_medias_identifies_et_conformes" ([bool]($dry -and $dry.ok)) ""
if (-not ($dry -and $dry.ok)) { Log "ARRÊT : provenance non démontrée pour les huit médias. Aucune révocation."; exit 1 }
if ($DryRun) { Log "Vérifications seules (-DryRun) : aucune révocation."; exit 0 }
$answer = Read-Host "Révoquer ces HUIT médias fictifs (irréversible, rien n'est supprimé) ? Taper REVOQUER pour confirmer"
if ($answer -cne "REVOQUER") { Log "Annulé par l'utilisateur : aucune révocation."; exit 1 }

Log ""; Log ">>> Révocation (mécanisme officiel)"
$invBefore = Inventory
$t0 = Psql "SELECT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS')"
$raw = Revoke @()
$rep = Json $raw
Set-Content -Path ([System.IO.Path]::ChangeExtension($log, ".json")) -Value (Mask $raw) -Encoding UTF8
foreach ($k in @("tous_revoques", "justification_enregistree", "diffusion_coupee_epoch", "fichiers_et_metadonnees_conserves", "historique_antivirus_inchange", "plus_jamais_retraites", "anomalie_de_reconciliation_close", "revocations_auditees")) {
    Result $k ([bool]($rep -and $rep.$k)) ""
}
if ($rep -and $rep.erreur) { Log "    erreur : $($rep.erreur)" }
$invAfter = Inventory
Result "fichiers_conserves_dans_rustfs" ($invBefore -and $invAfter -and $invAfter.'nl-media-quarantine' -eq $invBefore.'nl-media-quarantine' -and $invAfter.'nl-media-clean' -eq $invBefore.'nl-media-clean') "avant=$($invBefore | ConvertTo-Json -Compress) après=$($invAfter | ConvertTo-Json -Compress)"

Log ""; Log ">>> Réconciliation du worker : l'anomalie n'est plus consignée (trois cycles de 60 s)"
Start-Sleep -Seconds 190
$t1 = Psql "SELECT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS')"
$reports = Psql "SELECT count(*) FROM audit_logs WHERE action = 'media.reconcile_report' AND occurred_at > (TIMESTAMP '$t0' AT TIME ZONE 'UTC') + interval '70 seconds'"
Result "plus_aucun_compte_rendu_d_anomalie" ($reports -eq "0") "comptes rendus entre $t0 + 70 s et $t1 (UTC) = $reports"
$wst = (docker compose --profile media ps --format '{{.Service}}={{.State}}/{{.Health}}' media-worker 2>&1 | Out-String).Trim()
Result "worker_toujours_operationnel" ($wst -match 'media-worker=running/healthy') $wst

Log ""; Log "================ SYNTHÈSE ================"
foreach ($k in $results.Keys) { Log ("{0,-44} {1}" -f $k, $(if ($results[$k]) { "PASS" } else { "FAIL" })) }
$fails = @($results.Keys | Where-Object { -not $results[$_] })
Log "Total : $($results.Count) contrôles, $($fails.Count) échec(s) — journal $log"
exit $(if ($fails.Count) { 1 } else { 0 })
