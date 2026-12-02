# =============================================================================
# NurseLearn AI — Validation de la phase 2.2.4 (inscriptions pédagogiques et parcours apprenant)
# Usage (PowerShell, à la racine du dépôt C:\NurseLearnAI-git, branche phase-2.2.4-enrollment-learning-journey) :
#   powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.4.ps1
#
# 0. état Git : migrations historiques inchangées, seules 0011 et 0012 ajoutées ; fichiers présents ;
# 1. INVENTAIRE avant toute modification : volumes, compteurs PostgreSQL, objets S3 ;
# 2. non-régression complète : scripts\validate-phase2.2.3e.ps1 -Stage e3 (2.2.3-e → 2.2.3-d → R3 → D14 →
#    2.2.3-c … 1.2, 24 parcours médias, sauvegarde et restauration isolée) ; la pile est reconstruite et
#    le conteneur `migrate` applique 0011 et 0012 ;
# 3. migrations 0011 (E1-1) et 0012 : en-tête, verify_head (79 tables), privilèges (aucune écriture directe
#    de l'API sur les inscriptions, la progression et l'historique), fonctions contrôlées ;
# 4. services : PostgreSQL et rôles (D14), Redis, RustFS, ClamAV (signatures fraîches), diffusion, Web ;
# 5. pytest sur la pile réelle : TOUTE la suite PostgreSQL (dont concurrence E1-1, 0012, D14) et TOUTE la
#    suite API (dont inscriptions, adversariaux, D3-6, diffusion, R3 RustFS réel, ClamAV réel) ; Ruff, mypy ;
# 6. Web : typecheck, lint, format, Vitest, build, aucun secret côté navigateur ;
# 7. données FICTIVES non médicales (scripts/e2e_learning_setup.py) et 22 parcours apprenant Playwright + axe
#    (Google Chrome), captures dans docs\validation-logs\captures-2.2.4-<date> ;
# 8. intégrité : aucun volume, aucune donnée, aucun objet perdu ; aucune publication médicale ; pilote PAB
#    en brouillon ; aucune URL publique ni présignée.
# Ne supprime aucun volume ni aucune donnée. Journal : docs\validation-logs\phase2.2.4-<date>.log
# =============================================================================
$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = New-Object System.Text.UTF8Encoding $false

$root = (Get-Location).Path
if (-not (Test-Path "$root\compose.yaml")) { Write-Error "Lancer depuis la racine du dépôt (C:\NurseLearnAI-git)."; exit 2 }
if (-not (Test-Path "$root\.env")) { Write-Error ".env absent."; exit 2 }
$logDir = Join-Path $root "docs\validation-logs"
New-Item -ItemType Directory -Force $logDir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $logDir "phase2.2.4-$stamp.log"
$results = [ordered]@{}
$secrets = @()

function Mask([string]$text) { foreach ($s in $script:secrets) { if ($s -and $s.Length -ge 6) { $text = $text.Replace($s, "***") } }; return $text }
function Log([string]$msg) { $line = Mask $msg; Write-Host $line; Add-Content -Path $script:log -Value $line -Encoding UTF8 }
function Result([string]$name, [bool]$ok, [string]$detail = "") {
    $script:results[$name] = $ok
    $tag = if ($ok) { "PASS" } else { "FAIL" }
    Log "    => [$tag] $name $detail"
}
function ReadEnv {
    $vars = @{}
    Get-Content "$root\.env" | Where-Object { $_ -match '^\s*[A-Z0-9_]+=' } | ForEach-Object { $k, $v = $_ -split '=', 2; $vars[$k.Trim()] = $v.Trim() }
    return $vars
}
function Json([string]$raw) { try { return (($raw -split "`n" | Where-Object { $_ -match '^\s*\{' } | Select-Object -Last 1) | ConvertFrom-Json) } catch { return $null } }

Log "NurseLearn AI — validation 2.2.4 (inscriptions pédagogiques et parcours apprenant) — $(Get-Date -Format o)"
$branch = git branch --show-current 2>$null
Log "Git : $branch @ $(git rev-parse --short HEAD 2>$null)"
Result "branche_2_2_4" ($branch -like "phase-2.2.4*" -or $branch -match '^phase-2\.(2\.[5-9]|3\.1-)') $branch
$dirty = (git status --porcelain --untracked-files=no 2>$null | Where-Object { $_ -notmatch 'docs/validation-logs' }) -join " "
Result "git_sans_modification_locale" ([string]::IsNullOrWhiteSpace($dirty)) $dirty
$hist = (git diff --diff-filter=MD --name-only origin/main...HEAD -- database/schema services/api/alembic/versions 2>$null) -join " "
Result "migrations_historiques_inchangees" ([string]::IsNullOrWhiteSpace($hist)) $hist
$added = @(git diff --diff-filter=A --name-only origin/main...HEAD -- database/schema services/api/alembic/versions 2>$null | Sort-Object) -join " "
$expected = @(
    "database/schema/0011_media_attach_version_lock.sql", "database/schema/0011_media_attach_version_lock_down.sql",
    "database/schema/0012_enrollment_learning_journey.sql", "database/schema/0012_enrollment_learning_journey_down.sql",
    "services/api/alembic/versions/0011_media_attach_version_lock.py", "services/api/alembic/versions/0012_enrollment_learning_journey.py"
) | Sort-Object
# Sur une étape ultérieure (2.2.5+, enchaînement par son propre script) : 0011 et 0012 sont déjà dans main ; elles
# doivent être présentes et intactes (contrôle « migrations historiques » ci-dessus), et aucune n'est réajoutée ; les
# migrations ajoutées sont contrôlées par le script de l'étape concernée.
$m1112 = @($expected | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_)) }).Count -eq 0
Result "seules_migrations_ajoutees_0011_0012" ($(if ($branch -like "phase-2.2.4*") { $added -eq ($expected -join " ") } else { $m1112 -and $added -notmatch '001[12]_' })) $added
$files = @(
    "services\api\app\domains\learning\access.py", "services\api\app\domains\learning\router.py", "services\api\app\domains\learning\manage.py",
    "database\tests\test_e1_1_attach_lock.py", "database\tests\test_enrollments_learning_journey.py",
    "services\api\tests\api\test_learning.py", "services\api\tests\api\test_learning_adversarial.py",
    "apps\web\app\[locale]\apprendre\page.tsx", "apps\web\app\[locale]\apprendre\formations\[id]\lecons\[lessonId]\page.tsx",
    "apps\web\app\[locale]\etablissement\[org]\inscriptions\page.tsx", "apps\web\e2e\apprentissage.spec.ts",
    "scripts\e2e_learning_setup.py", "docs\PHASE2.2.4-PLAN.md", "docs\VALIDATION-PHASE2.2.4.md", "docs\PHASE2.3-READINESS.md"
)
$missing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_)) })
Result "fichiers_2_2_4_presents" ($missing.Count -eq 0) "absents=$($missing -join ',')"

$envVars = ReadEnv
foreach ($k in $envVars.Keys) { if ($k -match 'PASSWORD|SECRET|SIGNING|TOKEN|API_KEY' -and $envVars[$k]) { $script:secrets += $envVars[$k] } }
$PGU = $envVars['POSTGRES_USER']; if (-not $PGU) { $PGU = "nurselearn" }
$PGDB = $envVars['POSTGRES_DB']; if (-not $PGDB) { $PGDB = "nurselearn" }
$PGPW = $envVars['POSTGRES_PASSWORD']
$S3AK = if ($envVars['S3_ACCESS_KEY']) { $envVars['S3_ACCESS_KEY'] } else { "nurselearn" }
$rootSk = $envVars['S3_SECRET_KEY']
function Psql([string]$sql, [string]$db = $PGDB) { (docker compose exec -T postgres psql -U $PGU -d $db -X -q -At -c $sql 2>&1 | ForEach-Object { "$_" }) -join " " }
function Ops([string]$opt) { (docker compose run --rm --no-deps -T s3-init python -m app.ops.s3_provision $opt 2>&1 | ForEach-Object { "$_" }) -join "`n" }
$COUNTS = "SELECT (SELECT count(*) FROM users) || ' ' || (SELECT count(*) FROM user_roles) || ' ' || (SELECT count(*) FROM organizations) || ' ' || (SELECT count(*) FROM programs) || ' ' || (SELECT count(*) FROM lesson_versions) || ' ' || (SELECT count(*) FROM program_releases) || ' ' || (SELECT count(*) FROM media_assets) || ' ' || (SELECT count(*) FROM enrollments) || ' ' || (SELECT count(*) FROM learning_events) || ' ' || (SELECT count(*) FROM audit_logs)"

# -----------------------------------------------------------------------------
# 1. Inventaire AVANT modification
# -----------------------------------------------------------------------------
Log ""; Log ">>> Inventaire avant validation"
$volsBefore = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" } | Sort-Object)
Log "    volumes : $($volsBefore -join ', ')"
docker compose up -d --wait postgres s3 2>&1 | Out-Null
$countsBefore = Psql $COUNTS
$publishedBefore = Psql "SELECT count(*) FROM programs WHERE status = 'published'"
Log "    programmes publiés (base de développement) : $publishedBefore"
Log "    base (users user_roles organizations programs lesson_versions program_releases media_assets enrollments learning_events audit_logs) = $countsBefore"
docker compose build s3-init 2>&1 | Out-Null
$invBefore = Json (Ops "--inventory")
Log "    objets S3 : $(if ($invBefore) { $invBefore | ConvertTo-Json -Compress } else { 'illisible' })"

# Préparation / archivage des contenus fictifs (conteneur Python éphémère sur le réseau de la pile).
function SetupPy([string]$fixtures, [string]$extra, [string]$cmd) {
    New-Item -ItemType Directory -Force -Path $fixtures | Out-Null
    (docker run --rm --network nurselearn_default -v "${root}:/repo" -v "${fixtures}:/fixtures" -w /repo `
        -e API_URL=http://api:8000 -e "ADMIN_DSN=postgresql://${PGU}:${PGPW}@postgres:5432/${PGDB}" `
        -e "REDIS_URL=redis://:$($envVars['REDIS_PASSWORD'])@redis:6379/0" -e S3_ENDPOINT=http://s3:9000 `
        -e S3_UPLOADER_KEY=nl-api-uploader -e "S3_UPLOADER_SECRET=$($envVars['S3_API_SECRET_KEY'])" `
        -e QUARANTINE_BUCKET=nl-media-quarantine -e FIXTURES_DIR=/fixtures -e PYTHONDONTWRITEBYTECODE=1 `
        python:3.12-slim sh -c "pip install -q --disable-pip-version-check --root-user-action=ignore -e services/api $extra >/dev/null 2>&1 && $cmd" 2>&1 | Out-String)
}
# Contenus encore publiés des programmes fictifs de parcours (code « e2e-<tag>- ») : éditions, versions.
$FICTIVE_PUBLISHED = "SELECT (SELECT count(*) FROM program_releases r JOIN programs p ON p.id = r.program_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND r.status = 'published') || '|' || (SELECT count(DISTINCT mv.id) FROM programs p JOIN program_releases r ON r.program_id = p.id JOIN program_release_modules m ON m.release_id = r.id JOIN module_versions mv ON mv.id = m.module_version_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND mv.status = 'published' AND NOT nl_module_version_in_published_release(mv.id)) || '|' || (SELECT count(DISTINCT lv.id) FROM programs p JOIN program_releases r ON r.program_id = p.id CROSS JOIN LATERAL nl_release_lessons(r.id) x JOIN lesson_versions lv ON lv.id = x.lesson_version_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND lv.status = 'published' AND NOT nl_lesson_version_in_published_release(lv.id))"

# Mémoire disponible (diagnostic) et construction des images UNE PAR UNE avant la chaîne : la
# non-régression 1.2 lance « docker compose up --build », qui construit toutes les images en parallèle
# (dont « next build ») ; sur un poste à mémoire limitée, le moteur Docker s'interrompait (EOF, mémoire
# insuffisante). Les images construites ici sont reprises du cache : aucune étape ni contrôle n'est retiré.
$ramGo = try { [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1) } catch { "?" }
function FreeGo { try { [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB, 1) } catch { "?" } }
function LogMem([string]$when) {
    $m = try { Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory } catch { $null }
    $detail = if ($m) { " ; disponible $([math]::Round($m.AvailableBytes / 1GB, 1)) Go ; engagée $([math]::Round($m.CommittedBytes / 1GB, 1)) / $([math]::Round($m.CommitLimit / 1GB, 1)) Go" } else { "" }
    $wsl = [math]::Round((@(Get-Process -Name vmmem, vmmemWSL -ErrorAction SilentlyContinue) | Measure-Object WorkingSet64 -Sum).Sum / 1GB, 1)
    Log "    mémoire du poste ($when) : libre $(FreeGo) Go$detail ; WSL2 $wsl Go"
}
$freeGo = FreeGo
$dockerGo = try { [math]::Round([double]((docker info --format "{{.MemTotal}}" 2>$null | Out-String).Trim()) / 1GB, 1) } catch { "?" }
Log "    mémoire : poste $ramGo Go (libre $freeGo Go), moteur Docker $dockerGo Go"
LogMem "avant la non-régression"
$built = @()
foreach ($svc in @("s3-init", "migrate", "api", "media-delivery", "media-worker", "web")) {
    docker compose --profile media build $svc 2>&1 | Out-Null
    $built += "$svc=$LASTEXITCODE"
}
Result "images_construites_une_par_une" (@($built | Where-Object { $_ -notmatch '=0$' }).Count -eq 0) ($built -join " ")

# Reliquats des passages précédents : archiver une édition laisse ses versions de modules et de leçons
# publiées (conception 0006) ; le contrôle 2.2.2-a « aucun contenu publié » les compte. Archivage motivé
# par le workflow éditorial (jamais de suppression), AVANT la chaîne de non-régression.
docker compose up -d --wait postgres redis s3 api 2>&1 | Out-Null

# RustFS joignable depuis Windows (127.0.0.1:9000, accès anonyme refusé = 403) : les contrôles R3, 2.2.3-b
# et 2.2.3-c l'interrogent depuis l'hôte. Au passage du 26/11, le relais de port de Docker Desktop ne
# répondait plus (-1, aucune réponse) jusqu'au redémarrage de RustFS par R3. Sonde, et si besoin
# redémarrage NON destructif du seul conteneur s3 (volume conservé), comme le fait R3 ; journalisé.
function S3Probe {
    try { $r = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:9000/nl-media-clean/" -TimeoutSec 15 -ErrorAction Stop; return "$([int]$r.StatusCode)" }
    catch { if ($_.Exception.Response) { return "$([int]$_.Exception.Response.StatusCode)" } else { return "-1 ($($_.Exception.Message))" } }
}
$probe = S3Probe
$probeNote = "sonde=$probe"
if ($probe -ne "403") {
    docker compose restart s3 2>&1 | Out-Null
    docker compose up -d --wait s3 2>&1 | Out-Null
    $probe = S3Probe
    $probeNote += " ; après redémarrage de s3 : $probe"
}
Result "rustfs_joignable_depuis_windows_anonyme_403" ($probe -eq "403") $probeNote
$fxPre = Join-Path $env:TEMP "nl-e2e-reliquats-$stamp"
$left = SetupPy $fxPre "" "python scripts/e2e_learning_setup.py --archive-leftovers"
Remove-Item -LiteralPath $fxPre -Recurse -Force -ErrorAction SilentlyContinue
$leftPub = Psql $FICTIVE_PUBLISHED
Result "reliquats_fictifs_archives_avant_non_regression" ($left -match '"versions_archived"' -and $leftPub -eq "0|0|0") "$((($left -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 1)) ; publiés (éditions|versions de module|versions de leçon) = $leftPub"

# -----------------------------------------------------------------------------
# 2. Non-régression complète : 2.2.3-e (e3) → 2.2.3-d → R3 → D14 → … → 1.2
# -----------------------------------------------------------------------------
Log ""; Log ">>> Non-régression : scripts\validate-phase2.2.3e.ps1 -Stage e3 (et toute la chaîne antérieure)"
$regStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\validate-phase2.2.3e.ps1" -Stage e3 | Out-Null
$reg = Get-ChildItem "$logDir\phase2.2.3e-*.log" | Where-Object { $_.CreationTime -ge $regStart } | Sort-Object LastWriteTime | Select-Object -Last 1
if (-not $reg) {
    Result "non_regression_2_2_3e_et_anterieures" $false "aucun nouveau journal"
} else {
    $summary = Select-String -Path $reg.FullName -Pattern "^Total : (\d+) contrôles 2\.2\.3-e e3.*, (\d+) échec" | Select-Object -Last 1
    $fails = if ($summary) { [int]$summary.Matches[0].Groups[2].Value } else { -1 }
    Select-String -Path $reg.FullName -Pattern "=> \[FAIL\]" | ForEach-Object { Log "    $($_.Line.Trim())" }
    Result "non_regression_2_2_3e_et_anterieures" ($fails -eq 0) "$($summary.Line) — journal $($reg.Name)"
    foreach ($l in (Select-String -Path $reg.FullName -Pattern "playwright_24_parcours|non_regression_2_2_3d|restauration_isolee_conforme|tests_diffusion_non_regression" | ForEach-Object { $_.Line.Trim() })) { Log "    $l" }
}

# -----------------------------------------------------------------------------
# 3. Migrations 0011 (E1-1) et 0012 ; privilèges
# -----------------------------------------------------------------------------
Log ""; Log ">>> Migrations 0011 et 0012, privilèges PostgreSQL"
LogMem "après la non-régression"

# Sauvegarde (2.2.4, décision du 28/11) : reprise GARANTIE du worker après un échec volontaire, et refus d'une
# sauvegarde concurrente (verrou exclusif). La sauvegarde complète elle-même est validée par la 2.2.3-e.
Log ""; Log ">>> Sauvegarde : reprise du worker après échec volontaire, refus d'une sauvegarde concurrente"
$bkStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\backup-restore-media.ps1" -SimulateFailure 2>&1 | Out-Null
$sf = Get-ChildItem "$logDir\backup-restore-*.json" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $bkStart } | Sort-Object LastWriteTime | Select-Object -Last 1
$sfr = if ($sf) { try { Get-Content $sf.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null } } else { $null }
Result "sauvegarde_echec_volontaire_worker_repris" ([bool]($sfr -and $sfr.echec_simule -and -not $sfr.ok -and $sfr.worker_pause.ok -and $sfr.worker_reprise.ok -and $sfr.taches_redis_conservees -and -not $sfr.backup)) "pause=$($sfr.worker_pause.ok) (code $($sfr.worker_pause.code_de_sortie), analyses $($sfr.worker_pause.analyses_en_cours), sessions $($sfr.worker_pause.sessions_worker_ouvertes)) ; reprise=$($sfr.worker_reprise.etat) auto-vérification=$($sfr.worker_reprise.auto_verification) ; Redis $($sfr.worker_pause.file_avant) -> $($sfr.worker_reprise.file_apres)"
# Un worker volontairement arrêté AVANT la sauvegarde n'est jamais redémarré par elle (audit avant push, 29/11).
docker compose --profile media stop -t 300 media-worker 2>&1 | Out-Null
$wsBefore = (docker compose --profile media ps -a --format '{{.State}}/{{.Health}}' media-worker 2>$null | Out-String).Trim()
$bkStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\backup-restore-media.ps1" -SimulateFailure 2>&1 | Out-Null
$ws = Get-ChildItem "$logDir\backup-restore-*.json" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $bkStart } | Sort-Object LastWriteTime | Select-Object -Last 1
$wsr = if ($ws) { try { Get-Content $ws.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null } } else { $null }
$wsAfter = (docker compose --profile media ps -a --format '{{.State}}/{{.Health}}' media-worker 2>$null | Out-String).Trim()
docker compose --profile media start media-worker 2>&1 | Out-Null   # relancé par la validation, qui l'avait arrêté
$wsBack = ""; for ($i = 0; $i -lt 60; $i++) { $wsBack = (docker compose --profile media ps --format '{{.State}}/{{.Health}}' media-worker 2>$null | Out-String).Trim(); if ($wsBack -match '^running/healthy') { break }; Start-Sleep -Seconds 5 }
Result "sauvegarde_worker_arrete_non_redemarre" ([bool]($wsBefore -notmatch '^running' -and $wsr -and $wsr.worker_pause.deja_arrete -and $wsr.worker_reprise.non_redemarre -and $wsAfter -notmatch '^running' -and $wsBack -match '^running/healthy')) "avant=$wsBefore ; après la procédure=$wsAfter ; relancé ensuite par la validation=$wsBack"
$lockPath = Join-Path $root "backups\.sauvegarde.lock"
$held = $null
try { $held = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None) } catch { $held = $null }
$wBefore = (docker compose --profile media ps --format '{{.State}}/{{.Health}}' media-worker 2>$null | Out-String).Trim()
powershell -ExecutionPolicy Bypass -File "$root\scripts\backup-restore-media.ps1" 2>&1 | Out-Null
$concCode = $LASTEXITCODE
if ($held) { $held.Close() }
$wAfter = (docker compose --profile media ps --format '{{.State}}/{{.Health}}' media-worker 2>$null | Out-String).Trim()
Result "sauvegarde_concurrente_refusee" ([bool]$held -and $concCode -eq 3 -and $wAfter -match '^running/healthy' -and $wBefore -eq $wAfter) "verrou tenu=$([bool]$held) ; code=$concCode ; worker $wBefore -> $wAfter (non interrompu)"
docker compose --profile media up -d --wait 2>&1 | Out-Null
$rev = Psql "SELECT version_num FROM alembic_version"
# 2.3.1 : 0013 appliquée par-dessus 0012 (contrôlée par validate-phase2.3.1.ps1) ; 0012 reste exigée partout ailleurs.
Result "migration_0012_appliquee" ($rev -eq "0012_enrollment_learning_journey" -or ($branch -match '^phase-2\.3\.1-' -and $rev -eq "0013_assessment_versioning")) $rev
$verify = (docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -v ON_ERROR_STOP=1 -f /database/checks/verify_head.sql 2>&1 | ForEach-Object { "$_" }) -join " "
$expTables = if ($rev -eq "0013_assessment_versioning") { 84 } else { 79 }
Result "verify_head_79_tables" ($verify -match "OK : $expTables tables") (($verify -replace '\s+', ' ').Trim())
$lock = Psql "SELECT bool_and(position('FOR NO KEY UPDATE' IN prosrc) > 0 AND position('FOR NO KEY UPDATE' IN prosrc) < position('lesson_version_media' IN prosrc)) FROM pg_proc WHERE proname IN ('nl_media_attach','nl_media_detach')"
Result "e1_1_verrou_de_version_en_tete" ($lock -eq "t") $lock
$writes = Psql "SELECT count(*) FROM unnest(ARRAY['enrollments','student_progress','learning_events','enrollment_status_events','program_release_retractions','program_enrollment_policies']) t, unnest(ARRAY['INSERT','UPDATE','DELETE','TRUNCATE']) p WHERE has_table_privilege('nl_api', t, p)"
Result "api_sans_ecriture_directe_apprentissage" ($writes -eq "0") "droits d'écriture de nl_api = $writes"
$fns = Psql "SELECT string_agg(proname || ':' || prosecdef || ':' || has_function_privilege('nl_api', oid, 'EXECUTE') || ':' || has_function_privilege('public', oid, 'EXECUTE') || ':' || pg_get_userbyid(proowner), ',' ORDER BY proname) FROM pg_proc WHERE proname IN ('nl_enroll','nl_enrollment_transition','nl_learning_record','nl_release_retract','nl_program_set_enrollment_policy')"
Result "fonctions_controlees_0012" ($fns -eq "nl_enroll:true:true:false:nl_owner,nl_enrollment_transition:true:true:false:nl_owner,nl_learning_record:true:true:false:nl_owner,nl_program_set_enrollment_policy:true:true:false:nl_owner,nl_release_retract:true:true:false:nl_owner") $fns
$roles = Psql "SELECT count(*) FROM roles"
$newPerms = Psql "SELECT count(*) FROM permissions WHERE code LIKE 'enroll%' OR code LIKE 'learning:%' AND code <> 'learning:participate'"
Result "aucun_nouveau_role_ni_permission" ($newPerms -eq "0") "rôles=$roles ; permissions d'inscription ajoutées=$newPerms (gestion par cohort:manage)"

# -----------------------------------------------------------------------------
# 4. Services de la pile réelle
# -----------------------------------------------------------------------------
Log ""; Log ">>> Services : PostgreSQL et rôles, Redis, RustFS, ClamAV, diffusion, Web"
$states = (docker compose --profile media ps --format '{{.Service}}={{.State}}/{{.Health}}' 2>&1 | Out-String).Trim() -replace "`r?`n", " "
$needed = @('postgres', 'redis', 's3', 'clamd', 'api', 'media-delivery', 'media-worker', 'web')
$down = @($needed | Where-Object { $states -notmatch "(^|\s)$_=running/(healthy)?(\s|$)" })
Result "services_en_fonctionnement" ($down.Count -eq 0) "$states"
$pgRoles = Psql "SELECT string_agg(rolname || ':' || rolsuper || rolcreaterole || rolcreatedb || rolbypassrls || rolcanlogin, ',' ORDER BY rolname) FROM pg_roles WHERE rolname IN ('nl_owner','nl_api','nl_media_scanner')"
Result "roles_postgresql_d14" ($pgRoles -eq "nl_api:falsefalsefalsefalsetrue,nl_media_scanner:falsefalsefalsefalsetrue,nl_owner:falsefalsefalsefalsefalse") $pgRoles
$rp = (docker compose exec -T redis sh -c 'redis-cli -a "$REDIS_PASSWORD" --no-auth-warning ping' 2>&1 | Out-String).Trim()
Result "redis_disponible" ($rp -eq "PONG") $rp
$s3 = Json (Ops "--inventory")
Result "rustfs_disponible" ($null -ne $s3) ""
$sc = Json ((docker compose exec -T media-worker python -m app.workers.media_scan --self-check 2>&1 | Out-String))
Result "clamav_signatures_fraiches" ($sc -and $sc.signatures_fresh -eq $true) "moteur=$($sc.engine_version) signatures=$($sc.signature_version) ($($sc.signature_age_hours) h)"

# -----------------------------------------------------------------------------
# 5. pytest (suites complètes), Ruff, mypy — pile réelle (PostgreSQL, Redis, RustFS, ClamAV)
# -----------------------------------------------------------------------------
Log ""; Log ">>> pytest : suites PostgreSQL et API complètes ; Ruff ; mypy"
LogMem "avant pytest"
Psql "DROP DATABASE IF EXISTS nl_validation_224 WITH (FORCE)" "postgres" | Out-Null
Psql "CREATE DATABASE nl_validation_224" "postgres" | Out-Null
$cid = (docker create -v "${root}:/repo" -w /repo --network nurselearn_default `
    -e "DATABASE_URL=postgresql+asyncpg://${PGU}:${PGPW}@postgres:5432/nl_validation_224" `
    -e "REDIS_URL=redis://:$($envVars['REDIS_PASSWORD'])@redis:6379/0" `
    -e NL_TEST_S3_ENDPOINT=http://s3:9000 -e NL_TEST_S3_KIND=rustfs -e "S3_ACCESS_KEY=$S3AK" -e "S3_SECRET_KEY=$rootSk" `
    -e NL_TEST_CLAMD_HOST=clamd -e NL_TEST_CLAMD_PORT=3310 -e "NL_TEST_SCANNER_PASSWORD=$($envVars['MEDIA_SCANNER_DB_PASSWORD'])" `
    -e MAILPIT_URL=http://mailpit:8025 -e SMTP_HOST=mailpit -e SMTP_PORT=1025 `
    -e "API_DB_PASSWORD=$($envVars['API_DB_PASSWORD'])" -e "NL_TEST_API_PASSWORD=$($envVars['API_DB_PASSWORD'])" -e "NL_TEST_ADMIN_DATABASE_URL=postgresql+psycopg://${PGU}:${PGPW}@postgres:5432/nl_validation_224" `
    -e NL_TEST_PGHOST=postgres -e NL_TEST_PGPORT=5432 -e NL_TEST_PGUSER=$PGU -e PGPASSWORD=$PGPW -e PYTHONDONTWRITEBYTECODE=1 -e DEBIAN_FRONTEND=noninteractive `
    python:3.12-slim sh -c "apt-get update -qq >/dev/null && apt-get install -y -qq postgresql-client >/dev/null && cd services/api && pip install -q --disable-pip-version-check --root-user-action=ignore -e '.[dev]' && alembic upgrade head && python -m app.seed && cd /repo && python -m pytest -v -rs -p no:cacheprovider -p no:logging database/tests ; a=`$? ; cd /repo/services/api && DATABASE_URL=postgresql+asyncpg://nl_api:$($envVars['API_DB_PASSWORD'])@postgres:5432/nl_validation_224 python -m pytest -v -rs -p no:cacheprovider -p no:logging tests ; b=`$? ; cd /repo && ruff check . >/tmp/r 2>&1 ; c=`$? ; ruff format --check . >>/tmp/r 2>&1 ; d=`$? ; tail -n 3 /tmp/r ; cd services/api && mypy app >/tmp/m 2>&1 ; e=`$? ; tail -n 1 /tmp/m ; echo NL_CODES=`$a/`$b/`$c/`$d/`$e ; [ `$a -eq 0 ] && [ `$b -eq 0 ] && exit 0 ; exit 1" 2>&1).Trim()
docker network connect nurselearn_media-scan $cid 2>&1 | Out-Null
$pyOut = (docker start -a $cid 2>&1 | Out-String)
$pyCode = [int](docker inspect -f "{{.State.ExitCode}}" $cid)
docker rm $cid 2>&1 | Out-Null
Psql "DROP DATABASE IF EXISTS nl_validation_224 WITH (FORCE)" "postgres" | Out-Null
# Statut pytest lu en fin de ligne, sensible à la casse : un nom de test contenant « error », « failed »
# ou « skipped » (ex. test_error_translation_codes) ne doit jamais être pris pour un statut.
$status = ' (PASSED|FAILED|SKIPPED|ERROR|XFAIL|XPASS)(\s+\[|\s*$)'
function StatusOf([string]$l) { $m = [regex]::Match($l, $status); if ($m.Success) { $m.Groups[1].Value } else { '' } }
$lines = @($pyOut -split "`n" | Where-Object { $_ -match '^\S+::test_.+? (PASSED|FAILED|SKIPPED|ERROR|XFAIL|XPASS)(\s+\[|\s*$)' } | ForEach-Object { $_.Trim() })
foreach ($l in ($pyOut -split "`n" | Where-Object { $_ -match '^=+ .*(passed|failed|error).* =+$' })) { Log "    $($l.Trim())" }
foreach ($l in ($lines | Where-Object { (StatusOf $_) -cne 'PASSED' })) { Log "    $l" }
foreach ($l in ($pyOut -split "`n" | Where-Object { $_ -match '^SKIPPED' })) { Log "    $($l.Trim())" }
$codes = ($pyOut -split "`n" | Where-Object { $_ -match '^NL_CODES=' } | Select-Object -Last 1)
if ($codes) { Log "    $($codes.Trim()) (base / API / ruff / format / mypy)" }
function FileTests([string]$file) { @($lines | Where-Object { $_ -match [regex]::Escape($file) }) }
function AllPassed([object[]]$set, [int]$min) { $set.Count -ge $min -and @($set | Where-Object { (StatusOf $_) -cne 'PASSED' }).Count -eq 0 }
Result "tests_concurrence_e1_1" (AllPassed (FileTests 'test_e1_1_attach_lock.py') 11) "$((FileTests 'test_e1_1_attach_lock.py').Count) tests (dont preuve négative sur une base 0010)"
Result "tests_sql_inscriptions_0012" (AllPassed (FileTests 'test_enrollments_learning_journey.py') 24) "$((FileTests 'test_enrollments_learning_journey.py').Count) tests"
Result "tests_archivage_versions_independantes" (AllPassed (FileTests 'test_fictive_leftovers_archiving.py') 4) "$((FileTests 'test_fictive_leftovers_archiving.py').Count) tests (versions citées par une autre édition publiée jamais archivées)"
Result "tests_d14_roles_postgresql" (AllPassed (FileTests 'test_postgres_roles.py') 10) "$((FileTests 'test_postgres_roles.py').Count) tests"
Result "tests_api_inscriptions_et_parcours" (AllPassed (FileTests 'test_learning.py') 11) "$((FileTests 'test_learning.py').Count) tests"
Result "tests_adversariaux_complementaires" (AllPassed (FileTests 'test_learning_adversarial.py') 4) "$((FileTests 'test_learning_adversarial.py').Count) tests (session, compte, PostgreSQL, Redis, secrets)"
$d36 = @($lines | Where-Object { $_ -match 'test_enrolled_org_learner|test_range_requests_after_enrollment|test_long_stream_is_cut_when_the_enrollment' })
Result "tests_d3_6_diffusion_aux_inscrits" (AllPassed $d36 3) "$($d36.Count) tests"
Result "tests_diffusion_non_regression" (AllPassed (FileTests 'test_media_delivery.py') 30) "$((FileTests 'test_media_delivery.py').Count) tests"
Result "tests_r3_rustfs_reel" (AllPassed (FileTests 'test_s3_identities.py') 9) "$((FileTests 'test_s3_identities.py').Count) tests"
$skipped = @($lines | Where-Object { (StatusOf $_) -ceq 'SKIPPED' -and $_ -notmatch 'test_mailpit' })
Result "aucun_test_ignore_hors_mailpit" ($skipped.Count -eq 0) "$($skipped.Count) ignoré(s)"
$bad = @($lines | Where-Object { (StatusOf $_) -cin @('FAILED', 'ERROR', 'XPASS') })
Result "pytest_sans_echec" ($pyCode -eq 0 -and $lines.Count -ge 484 -and $bad.Count -eq 0) "code=$pyCode ; $($lines.Count) tests ; échecs=$($bad.Count)"
$c = if ($codes) { ($codes -replace 'NL_CODES=', '').Trim() -split '/' } else { @() }
Result "ruff_lint_et_format" ($c.Count -eq 5 -and $c[2] -eq "0" -and $c[3] -eq "0") "ruff=$($c[2]) format=$($c[3])"
Result "mypy" ($c.Count -eq 5 -and $c[4] -eq "0") "mypy=$($c[4])"

# -----------------------------------------------------------------------------
# 6. Web : typecheck, lint, format, Vitest, build, aucun secret côté navigateur
# -----------------------------------------------------------------------------
Log ""; Log ">>> Web : typecheck, lint, format, Vitest, build"
LogMem "avant les contrôles Web"
$webScript = 'npm ci --no-audit --no-fund --silent >/dev/null 2>&1; echo NL_CI=$?; npm run typecheck >/tmp/t 2>&1; echo NL_TYPECHECK=$?; npm run lint >/tmp/l 2>&1; echo NL_LINT=$?; npm run format:check >/tmp/f 2>&1; echo NL_FORMAT=$?; npx vitest run >/tmp/v 2>&1; echo NL_VITEST=$?; grep -E ''Tests '' /tmp/v | sed ''s/^/NL_VT_ALL /''; npx vitest run tests/learning.test.tsx >/tmp/a 2>&1; echo NL_VITEST_LEARNING=$?; grep -E ''Tests '' /tmp/a | sed ''s/^/NL_VT_LEARNING /''; npm run build >/tmp/b 2>&1; echo NL_BUILD=$?; if grep -rlE ''Bearer|MEDIA_DELIVERY|media-delivery|nl_session|API_INTERNAL|nl-media-|X-Amz|presign'' .next/static; then echo NL_BUNDLE=fuite; else echo NL_BUNDLE=propre; fi'
$w = (docker run --rm -v "${root}:/repo" -v /repo/apps/web/node_modules -v /repo/apps/web/.next -w /repo/apps/web -e NEXT_TELEMETRY_DISABLED=1 -e NO_COLOR=1 -e CI=1 node:22-bookworm sh -c $webScript 2>&1 | Out-String)
$w = $w -replace "\x1b\[[0-9;]*m", ''
if ($w -notmatch 'NL_CI=') {
    # Conteneur interrompu avant tout marqueur (ex. « error waiting for container: unexpected EOF ») : fin de sortie journalisée.
    Log "    sortie du conteneur Web sans marqueur — dernières lignes :"
    foreach ($l in @(($w -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 12)) { Log "      $l" }
}
git checkout -- apps/web/next-env.d.ts 2>$null | Out-Null
function Step([string]$k) { $m = [regex]::Match($w, "NL_$k=(\S+)"); if ($m.Success) { $m.Groups[1].Value } else { "?" } }
Result "web_typecheck_lint_format" ((Step "CI") -eq "0" -and (Step "TYPECHECK") -eq "0" -and (Step "LINT") -eq "0" -and (Step "FORMAT") -eq "0") "ci=$(Step 'CI') typecheck=$(Step 'TYPECHECK') lint=$(Step 'LINT') format=$(Step 'FORMAT')"
$vt = [regex]::Match($w, "NL_VT_ALL\s+Tests\s+(\d+) passed"); $vtFail = [regex]::Match($w, "NL_VT_ALL\s+Tests\s+.*?(\d+) failed")
$vl = [regex]::Match($w, "NL_VT_LEARNING\s+Tests\s+(\d+) passed")
Result "web_vitest" ((Step "VITEST") -eq "0" -and $vt.Success -and [int]$vt.Groups[1].Value -ge 78 -and -not $vtFail.Success -and $vl.Success -and [int]$vl.Groups[1].Value -ge 14) "réussis=$($vt.Groups[1].Value) dont parcours apprenant=$($vl.Groups[1].Value)"
Result "web_build_production" ((Step "BUILD") -eq "0") "build=$(Step 'BUILD')"
Result "web_aucun_secret_cote_navigateur" ((Step "BUNDLE") -eq "propre") "JavaScript client : $(Step 'BUNDLE')"

# -----------------------------------------------------------------------------
# 7. Parcours apprenant Playwright + axe sur la pile réelle (données fictives non médicales)
# -----------------------------------------------------------------------------
Log ""; Log ">>> 22 parcours apprenant Playwright + axe (pile réelle, Google Chrome)"
LogMem "avant les parcours"
docker compose --profile media up -d --wait --build web 2>&1 | Out-Null
$fx = Join-Path $env:TEMP "nl-e2e-learning-$stamp"
New-Item -ItemType Directory -Force $fx | Out-Null
$setupOut = SetupPy $fx "imageio-ffmpeg" "python scripts/e2e_learning_setup.py > /fixtures/learning.json"
$setup = $null
try { $setup = Get-Content (Join-Path $fx "learning.json") -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $setup = $null }
Result "preparation_donnees_fictives_non_medicales" ($null -ne $setup -and $setup.public.release -and $setup.private.release) "comptes=$(if ($setup) { @($setup.accounts.PSObject.Properties).Count } else { 0 }) $((($setupOut -split "`n") | Select-Object -Last 2) -join ' ')"
$cap = Join-Path $logDir "captures-2.2.4-$stamp"
New-Item -ItemType Directory -Force $cap | Out-Null
$pwScript = 'npm ci --no-audit --no-fund --silent >/dev/null 2>&1; npx playwright install --with-deps chrome >/dev/null 2>&1; echo NL_CHROME=$?; npx playwright test --project=chrome-learning --reporter=list,json; echo NL_PLAYWRIGHT=$?'
$pw = (docker run --rm --network nurselearn_default -v "${root}:/repo" -v /repo/apps/web/node_modules -v "${fx}:/fixtures" -v "${cap}:/captures" -w /repo/apps/web `
    -e E2E_BASE_URL=http://web:3000 -e E2E_LEARNING_FILE=/fixtures/learning.json -e E2E_CAPTURES=/captures `
    -e CI=1 -e NO_COLOR=1 -e PLAYWRIGHT_JSON_OUTPUT_NAME=/captures/resultats-apprentissage.json node:22-bookworm sh -c $pwScript 2>&1 | Out-String)
$report = $null
try { $report = Get-Content (Join-Path $cap "resultats-apprentissage.json") -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $report = $null }
$specs = @()
function Specs($suite) { foreach ($s in @($suite.specs)) { if ($s) { $script:specs += $s } }; foreach ($c in @($suite.suites)) { if ($c) { Specs $c } } }
if ($report) { foreach ($s in @($report.suites)) { Specs $s } }
foreach ($s in ($specs | Sort-Object title)) {
    # « ok » vaut aussi vrai pour un parcours SAUTÉ : seul le statut « expected » de chaque exécution compte.
    $states = @($s.tests | ForEach-Object { $_.status })
    $passed = $states.Count -gt 0 -and @($states | Where-Object { $_ -ne 'expected' }).Count -eq 0
    $label = if ($passed) { $s.title } else { "$($s.title) [statut : $(($states | Select-Object -Unique) -join ',')]" }
    Result "e2e_apprentissage_$(($s.title -split ' ')[0])" $passed $label
    if (-not $passed) {
        $err = @($s.tests | ForEach-Object { $_.results } | ForEach-Object { $_.error.message } | Where-Object { $_ }) | Select-Object -First 1
        if ($err) { Log ("      " + (($err -split "`n" | Select-Object -First 3) -join ' | ')) }
    }
}
$st = if ($report) { $report.stats } else { $null }
Result "playwright_22_parcours_sans_echec_ni_saut" ($st -and [int]$st.expected -eq 22 -and [int]$st.unexpected -eq 0 -and [int]$st.skipped -eq 0 -and [int]$st.flaky -eq 0) "réussis=$($st.expected) échecs=$($st.unexpected) sautés=$($st.skipped) instables=$($st.flaky) chrome=$([regex]::Match($pw, 'NL_CHROME=(\d+)').Groups[1].Value)"
$shots = @(Get-ChildItem $cap -Filter *.png -ErrorAction SilentlyContinue).Count
Result "captures_desktop_et_mobile" ($shots -ge 11) "$shots captures dans $(Split-Path $cap -Leaf)"
# Artefacts : aucun mot de passe des comptes fictifs ni secret de la pile dans les captures et rapports.
$leak = @()
$pw2 = if ($setup) { @($setup.accounts.PSObject.Properties | ForEach-Object { $_.Value.password }) } else { @() }
foreach ($f in (Get-ChildItem $cap -File -Recurse -ErrorAction SilentlyContinue)) {
    $bytes = [System.IO.File]::ReadAllBytes($f.FullName); $text = [System.Text.Encoding]::UTF8.GetString($bytes)
    foreach ($s in ($pw2 + $script:secrets)) { if ($s -and $s.Length -ge 12 -and $text.Contains($s)) { $leak += $f.Name } }
}
Result "captures_et_rapports_sans_secret" ($leak.Count -eq 0) "fichiers=$(@($leak | Select-Object -Unique) -join ',')"
# Les éditions fictives quittent le catalogue (archivage motivé) ; inscriptions et historique restent.
$arch = SetupPy $fx "" "python scripts/e2e_learning_setup.py --archive /fixtures/learning.json"
$fictPub = Psql $FICTIVE_PUBLISHED
Result "editions_fictives_archivees" ($arch -match '"archived"' -and $fictPub -eq "0|0|0") "$((($arch -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 1)) ; publiés (éditions|versions de module|versions de leçon) = $fictPub"
Remove-Item -LiteralPath $fx -Recurse -Force -ErrorAction SilentlyContinue
Result "fichiers_temporaires_retires" (-not (Test-Path -LiteralPath $fx)) ""

# -----------------------------------------------------------------------------
# 8. Intégrité et garde-fous
# -----------------------------------------------------------------------------
Log ""; Log ">>> Intégrité"
$volsAfter = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" })
$lostVols = @($volsBefore | Where-Object { $_ -notin $volsAfter })
Result "aucun_volume_supprime" ($lostVols.Count -eq 0) "avant=$($volsBefore.Count) après=$($volsAfter.Count) disparus=$($lostVols -join ',')"
$countsAfter = Psql $COUNTS
$b = "$countsBefore" -split ' '; $a = "$countsAfter" -split ' '
$lost = 0; for ($i = 0; $i -lt $b.Count; $i++) { if ([int64]$a[$i] -lt [int64]$b[$i]) { $lost++ } }
Result "aucune_donnee_perdue" ($a.Count -eq 10 -and $lost -eq 0) "avant=[$countsBefore] après=[$countsAfter]"
$integrity = Psql "SELECT (SELECT count(*) FROM enrollments e WHERE NOT EXISTS (SELECT 1 FROM program_releases r WHERE r.id = e.release_id AND r.program_id = e.program_id)) || ' ' || (SELECT count(*) FROM (SELECT user_id, program_id FROM enrollments WHERE status IN ('pending','active','suspended','withdrawn') GROUP BY 1, 2 HAVING count(*) > 1) d) || ' ' || (SELECT count(*) FROM student_progress WHERE first_viewed_at > last_activity_at) || ' ' || (SELECT count(*) FROM enrollments WHERE status = 'revoked' AND revoked_at IS NULL)"
Result "integrite_inscriptions_et_progression" ($integrity -eq "0 0 0 0") "édition incohérente / doublons vivants / dates / révocations sans date = $integrity"
$invAfter = Json (Ops "--inventory")
$objLost = 0
if ($invBefore -and $invAfter) { foreach ($p in $invBefore.PSObject.Properties) { if ($p.Name -ne 'ok' -and [int]$invAfter.($p.Name) -lt [int]$p.Value) { $objLost++ } } } else { $objLost = -1 }
Result "aucun_objet_s3_perdu" ($objLost -eq 0) "avant=$($invBefore | ConvertTo-Json -Compress) après=$($invAfter | ConvertTo-Json -Compress)"
$publishedAfter = Psql "SELECT count(*) FROM programs WHERE status = 'published'"
Result "aucun_programme_laisse_publie" ($publishedAfter -eq $publishedBefore) "programmes publiés avant=$publishedBefore après=$publishedAfter (éditions fictives archivées)"
$med = Psql "SELECT count(*) FROM programs WHERE is_medical AND status = 'published'"
Result "aucun_programme_medical_publie" ($med -eq "0") "programmes médicaux publiés = $med"
$pilot = Psql "SELECT status FROM programs WHERE code = 'pab-qc-socle'"
Result "pilote_pab_en_brouillon" ($pilot -eq "draft") $pilot
$presign = (git grep -n -E "generate_presigned|presigned_url|PublicRead|public-read" -- services apps 2>$null | Where-Object { $_ -notmatch 'tests/' }) -join " "
Result "aucune_url_publique_ni_presignee" ([string]::IsNullOrWhiteSpace($presign)) $presign
$hard = (git grep -n -i -E 'pab-qc|CA-QC|prepose' -- apps/web/app apps/web/lib apps/web/components services/api/app/domains/learning 2>$null) -join " "
Result "aucune_juridiction_ni_metier_code_en_dur" ([string]::IsNullOrWhiteSpace($hard)) $hard

LogMem "fin des contrôles"
Log ""; Log "================ SYNTHÈSE 2.2.4 ================"
$fail = 0
foreach ($k in $results.Keys) { $tag = if ($results[$k]) { "PASS" } else { "FAIL"; $fail++ }; Log ("{0,-55} {1}" -f $k, $tag) }
Log ("Total : {0} contrôles 2.2.4 (+ non-régression 2.2.3-e e3, 2.2.3-d, R3, D14, 2.2.3-c, 2.2.3-b, 2.2.3-a, 2.2.2-c, 2.2.2-b, 2.2.2-a, 2.2.1, 2.1, 1.2), {1} échec(s)" -f $results.Count, $fail)
Log "Journal : $log"
if ($fail -gt 0) { exit 1 } else { exit 0 }
