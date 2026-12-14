# =============================================================================
# NurseLearn AI — Validation de la Phase 2.2.6-b (composition des versions de module, archivage et abandon)
# Usage (PowerShell 5.1, racine du dépôt C:\NurseLearnAI-git, branche phase-2.2.6b-module-composition, pile démarrée) :
#   powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.6b.ps1
#
# Aucune migration, aucun endpoint, aucune dépendance : la phase ne modifie que l'interface Web, des tests et des
# scripts. Étapes :
# 0. CONTRÔLE PRÉALABLE BLOQUANT (lecture seule) : scripts\preflight-phase2.2.4.ps1 (10 services, aucune validation
#    concurrente, signatures ClamAV chargées = disque, âge + 5 h < 47 h, soit < 42 h) PLUS les exigences 2.2.6-b :
#    mémoire disponible ≥ 2,5 Go, espace disque ≥ 15 Go. Signatures trop anciennes : ARRÊT (code 4) ; attendre une
#    vraie mise à jour de freshclam, AUCUN contournement, aucun verdict artificiel, aucun seuil modifié ;
# 1. état Git : branche exacte, copie propre, AUCUNE modification de database/, de services/api/app, des
#    migrations, des workflows ni des dépendances ; fichiers de la phase présents ; aucune action DELETE ;
# 2. inventaire avant (volumes, compteurs, objets S3, 17 tables d'évaluation, empreintes des comptes — en mémoire) ;
# 3. SAUVEGARDE chiffrée vérifiée et restauration isolée AVANT les tests (scripts\backup-restore-media.ps1) ;
# 4. tests API 2.2.6-b + éditoriaux sur un PostgreSQL de TEST JETABLE (EV-3, scripts\nl-isolated-postgres.ps1) ;
#    preuve NÉGATIVE : la même suite visant le cluster applicatif est refusée par la garde avant toute instruction ;
# 5. Vitest (2.2.6-b et éditorial) ;
# 6. 13 parcours Playwright + axe 2.2.6-b (pile réelle, Google Chrome, FR/EN, bureau et mobile, données fictives) ;
# 7. non-régression COMPLÈTE : scripts\validate-phase2.3.1.ps1 (qui enchaîne 2.2.6-a → 2.2.4 → 2.2.3-e … → 1.2,
#    audits npm et pip, sauvegarde/restauration après 0013, `sauvegarde_worker_arrete_non_redemarre`) ;
# 8. intégrité : 0013 et une tête, 84 tables / 225 FK / 220 index / 135 déclencheurs, 17 tables d'évaluation vides,
#    5 volumes, données et objets S3 préexistants intacts, comptes conformes, worker fonctionnel, aucun verdict
#    artificiel, pilote PAB en brouillon, aucune publication médicale, aucun secret dans Git, branche non poussée.
# En cas d'échec : journal conservé ; la cause est à classer (produit, infrastructure, script) avant toute correction.
# Ne supprime aucun volume ni aucune donnée préexistante ; ne modifie ni Windows, ni WSL, ni la configuration Docker.
# Journal : docs\validation-logs\phase2.2.6b-<date>.log (hors Git).
# =============================================================================
$ErrorActionPreference = "Continue"
. "$PSScriptRoot\nl-isolated-postgres.ps1"   # EV-3 : cluster PostgreSQL de test jetable
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = New-Object System.Text.UTF8Encoding $false

$root = (Get-Location).Path
if (-not (Test-Path "$root\compose.yaml")) { Write-Error "Lancer depuis la racine du dépôt (C:\NurseLearnAI-git)."; exit 2 }
if (-not (Test-Path "$root\.env")) { Write-Error ".env absent."; exit 2 }
$logDir = Join-Path $root "docs\validation-logs"
New-Item -ItemType Directory -Force $logDir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $logDir "phase2.2.6b-$stamp.log"
$results = [ordered]@{}
$secrets = @()
$BRANCH = "phase-2.2.6b-module-composition"
$MIN_AVAILABLE_GB = 2.5
$MIN_DISK_GB = 15
$MAX_SIG_AGE_H = 42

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
function Summary {
    Log ""; Log "================ SYNTHÈSE 2.2.6-b ================"
    $f = 0
    foreach ($k in $script:results.Keys) { $tag = if ($script:results[$k]) { "PASS" } else { "FAIL"; $f++ }; Log ("{0,-62} {1}" -f $k, $tag) }
    Log ("Total : {0} contrôles 2.2.6-b (+ non-régression 2.3.1, 2.2.6-a, 2.2.4, 2.2.3-e, 2.2.3-d, R3, D14, 2.2.3-c, 2.2.3-b, 2.2.3-a, 2.2.2-c, 2.2.2-b, 2.2.2-a, 2.2.1, 2.1, 2.0, 1.2), {1} échec(s)" -f $script:results.Count, $f)
    Log "Journal : $script:log"
    return $f
}

$envVars = ReadEnv
foreach ($k in $envVars.Keys) { if ($k -match 'PASSWORD|SECRET|SIGNING|TOKEN|API_KEY|KEY' -and $envVars[$k]) { $script:secrets += $envVars[$k] } }
$PGU = if ($envVars['POSTGRES_USER']) { $envVars['POSTGRES_USER'] } else { "nurselearn" }
$PGDB = if ($envVars['POSTGRES_DB']) { $envVars['POSTGRES_DB'] } else { "nurselearn" }
$PGPW = $envVars['POSTGRES_PASSWORD']
$APIPW = $envVars['API_DB_PASSWORD']
function Psql([string]$sql, [string]$db = $PGDB) { (docker compose exec -T postgres psql -U $PGU -d $db -X -q -At -c $sql 2>&1 | ForEach-Object { "$_" }) -join " " }
function ApiPsql([string]$sql) { (docker compose exec -T -e "PGPASSWORD=$APIPW" postgres psql -h 127.0.0.1 -U nl_api -d $PGDB -X -q -At -c $sql 2>&1 | ForEach-Object { "$_" }) -join " " }
function Ops([string]$opt) { (docker compose run --rm --no-deps -T s3-init python -m app.ops.s3_provision $opt 2>&1 | ForEach-Object { "$_" }) -join "`n" }
$EVAL17 = @('questions', 'answers', 'question_references', 'quizzes', 'quiz_questions', 'exam_attempts', 'attempt_responses',
    'competencies', 'competency_scopes', 'learning_objectives', 'objective_competencies', 'competency_assessments',
    'quiz_versions', 'module_version_quizzes', 'question_safety_retractions', 'attempt_status_events', 'question_objectives')
function CountsOf([string[]]$tables) { Psql ("SELECT " + (($tables | ForEach-Object { "(SELECT count(*) FROM $_)" }) -join " || ' ' || ")) }
$COUNTS = "SELECT (SELECT count(*) FROM users) || ' ' || (SELECT count(*) FROM user_roles) || ' ' || (SELECT count(*) FROM organizations) || ' ' || (SELECT count(*) FROM programs) || ' ' || (SELECT count(*) FROM lesson_versions) || ' ' || (SELECT count(*) FROM program_releases) || ' ' || (SELECT count(*) FROM media_assets) || ' ' || (SELECT count(*) FROM enrollments) || ' ' || (SELECT count(*) FROM learning_events) || ' ' || (SELECT count(*) FROM audit_logs) || ' ' || (SELECT count(*) FROM medical_references) || ' ' || (SELECT count(*) FROM editorial_decisions)"
$TABLES = "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename <> 'alembic_version'"
$INVENTORY = "SELECT (SELECT count(*) FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace WHERE n.nspname = 'public' AND c.contype = 'f') || ' ' || (SELECT count(*) FROM pg_indexes WHERE schemaname = 'public') || ' ' || (SELECT count(*) FROM pg_trigger t JOIN pg_class r ON r.oid = t.tgrelid JOIN pg_namespace n ON n.oid = r.relnamespace WHERE n.nspname = 'public' AND NOT t.tgisinternal)"
# Données fictives de CE passage : programmes « e2e-<tag>- » encore publiés (éditions | versions de module | de leçon).
$FICTIVE_PUBLISHED = "SELECT (SELECT count(*) FROM program_releases r JOIN programs p ON p.id = r.program_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND r.status = 'published') || '|' || (SELECT count(DISTINCT mv.id) FROM programs p JOIN program_releases r ON r.program_id = p.id JOIN program_release_modules m ON m.release_id = r.id JOIN module_versions mv ON mv.id = m.module_version_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND mv.status = 'published' AND NOT nl_module_version_in_published_release(mv.id)) || '|' || (SELECT count(DISTINCT lv.id) FROM programs p JOIN program_releases r ON r.program_id = p.id CROSS JOIN LATERAL nl_release_lessons(r.id) x JOIN lesson_versions lv ON lv.id = x.lesson_version_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND lv.status = 'published' AND NOT nl_lesson_version_in_published_release(lv.id))"
function Snap { @(docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -At -v ON_ERROR_STOP=1 -f /database/checks/app_roles_snapshot.sql 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^(role:|proprietaires_et_acl\|)' }) }
function SnapSame($a, $b) { ($a.Count -gt 0) -and ($a.Count -eq $b.Count) -and (@(Compare-Object $a $b).Count -eq 0) }
$status = ' (PASSED|FAILED|SKIPPED|ERROR|XFAIL|XPASS)(\s+\[|\s*$)'
function StatusOf([string]$l) { $m = [regex]::Match($l, $status); if ($m.Success) { $m.Groups[1].Value } else { '' } }

Log "NurseLearn AI — validation 2.2.6-b (composition des versions de module, archivage, abandon) — $(Get-Date -Format o)"
docker compose up -d --wait postgres redis s3 2>&1 | Out-Null
$left = @(Remove-NlIsolatedLeftovers)
if ($left.Count) { Log "Conteneurs de test jetables d'un passage antérieur supprimés (étiquette et nom vérifiés) : $($left -join ', ')" }

# -----------------------------------------------------------------------------
# 0. Contrôle préalable bloquant (lecture seule)
# -----------------------------------------------------------------------------
Log ""; Log ">>> Contrôle préalable (scripts\preflight-phase2.2.4.ps1 + exigences 2.2.6-b), lecture seule"
$pStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\preflight-phase2.2.4.ps1" | Out-Null
$pCode = $LASTEXITCODE
$p = Get-ChildItem "$logDir\preflight-2.2.4-*.log" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $pStart } | Sort-Object LastWriteTime | Select-Object -Last 1
if ($p) { Select-String -Encoding UTF8 -Path $p.FullName -Pattern "=> \[FAIL\]|BLOCAGE|signatures_|memoire_|services_docker|aucune_validation" | ForEach-Object { Log "    $($_.Line.Trim())" } }
Result "controle_prealable_2_2_4_conditions_reunies" ($pCode -eq 0) "code=$pCode — journal $(if ($p) { $p.Name } else { 'absent' })"
$ageLine = if ($p) { Select-String -Encoding UTF8 -Path $p.FullName -Pattern "signatures_fraiches_pour_tout_le_passage .*âge=([0-9.,]+) h" | Select-Object -Last 1 } else { $null }
$age = if ($ageLine) { [double]($ageLine.Matches[0].Groups[1].Value -replace ',', '.') } else { -1 }
Result "signatures_clamav_moins_de_42_h" ($age -ge 0 -and $age -lt $MAX_SIG_AGE_H) "âge=$age h (exigé < $MAX_SIG_AGE_H h, soit âge + 5 h < 47 h ; limite applicative de 48 h inchangée)"
$sameSig = if ($p) { Select-String -Encoding UTF8 -Path $p.FullName -Pattern "=> \[PASS\] signatures_chargees_egales_disque" | Select-Object -Last 1 } else { $null }
Result "signatures_chargees_egales_disque" ([bool]$sameSig) "$(if ($sameSig) { $sameSig.Line.Trim() } else { 'non confirmé' })"
$os = Get-CimInstance Win32_OperatingSystem
$mem = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory
$availGB = [math]::Round($mem.AvailableBytes / 1GB, 1)
Result "memoire_disponible_2_5_go" ($availGB -ge $MIN_AVAILABLE_GB) "disponible=$availGB Go (≥ $MIN_AVAILABLE_GB) sur $([math]::Round($os.TotalVisibleMemorySize / 1MB, 1)) Go"
$drive = (Get-Item $root).PSDrive
$freeGB = [math]::Round($drive.Free / 1GB, 1)
Result "espace_disque_suffisant" ($freeGB -ge $MIN_DISK_GB) "$($drive.Name): libre=$freeGB Go (≥ $MIN_DISK_GB)"
$others = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match 'validate-phase|validate-r3|validate-d14|backup-restore-media' })
Result "aucune_autre_validation_en_cours" ($others.Count -eq 0) "processus=$(@($others | ForEach-Object { $_.ProcessId }) -join ',')"
$preOk = $pCode -eq 0 -and $results["signatures_clamav_moins_de_42_h"] -and $results["signatures_chargees_egales_disque"] -and $results["memoire_disponible_2_5_go"] -and $results["espace_disque_suffisant"] -and $results["aucune_autre_validation_en_cours"]
if (-not $preOk) {
    Log ""
    Log "ARRÊT PROPRE : contrôle préalable bloquant. Aucune modification : pas de reconstruction, pas de test, aucune donnée touchée."
    Log "Signatures trop anciennes : attendre une vraie mise à jour de freshclam (aucun contournement, aucun seuil modifié)."
    [void](Summary); exit 4
}

# -----------------------------------------------------------------------------
# 1. État Git et périmètre
# -----------------------------------------------------------------------------
Log ""; Log ">>> État Git et périmètre"
$branch = git branch --show-current 2>$null
$head = git rev-parse --short HEAD 2>$null
Log "    $branch @ $head"
Result "branche_2_2_6b" ($branch -eq $BRANCH) $branch
$dirty = (git status --porcelain --untracked-files=no 2>$null | Where-Object { $_ -notmatch 'docs/validation-logs' }) -join " "
Result "git_sans_modification_locale" ([string]::IsNullOrWhiteSpace($dirty)) $dirty
git merge-base --is-ancestor origin/main HEAD 2>$null
Result "branche_issue_de_main" ($LASTEXITCODE -eq 0) "origin/main=$(git rev-parse --short origin/main 2>$null)"
$changed = @(git diff --name-only origin/main...HEAD 2>$null)
$forbidden = @($changed | Where-Object { $_ -match '^(database/|services/api/app/|services/api/alembic/|services/api/pyproject\.toml|\.github/|apps/web/package(-lock)?\.json|compose\.yaml)' })
Result "perimetre_sans_schema_api_dependances_ni_workflows" ($forbidden.Count -eq 0) "hors périmètre : $(if ($forbidden.Count) { $forbidden -join ', ' } else { 'aucun' }) ($($changed.Count) fichiers modifiés)"
$files = @(
    "apps\web\app\[locale]\edition\modules\[id]\page.tsx", "apps\web\app\[locale]\edition\modules\[id]\versions\[vid]\page.tsx",
    "apps\web\components\edition\ModuleVersionEditor.tsx", "apps\web\components\edition\LifecycleActions.tsx",
    "apps\web\components\edition\PendingSubmit.tsx", "apps\web\lib\editorial-pending.ts", "apps\web\lib\editorial-actions.ts",
    "apps\web\tests\module-versions.test.tsx", "apps\web\e2e\edition-266b.spec.ts", "scripts\e2e_266b_setup.py",
    "services\api\tests\api\test_editorial_266b.py", "docs\PHASE2.2.6B-PLAN.md", "docs\PHASE2.2.6B-TRACEABILITY.md",
    "docs\VALIDATION-PHASE2.2.6B.md", "components\media\ReauthCard.tsx"
) | ForEach-Object { if ($_ -like 'components\*') { "apps\web\$_" } else { $_ } }
$missing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_)) })
Result "fichiers_2_2_6b_presents" ($missing.Count -eq 0) "absents=$($missing -join ',')"
$reauthMoved = @(git diff --name-status origin/main...HEAD -- apps/web/components/media/ReauthCard.tsx 2>$null)
Result "reauthcard_reutilise_non_deplace" ($reauthMoved.Count -eq 0) "$(if ($reauthMoved.Count) { $reauthMoved -join ' ' } else { 'inchangé' })"
$actions = Get-Content -Raw -Encoding UTF8 (Join-Path $root "apps\web\lib\editorial-actions.ts")
Result "aucune_action_delete_de_version" (-not ($actions -match 'method:\s*"DELETE"')) "lib/editorial-actions.ts"
$remote = (git ls-remote --heads origin $branch 2>&1 | Out-String).Trim()
Result "branche_non_poussee_au_depart" ([string]::IsNullOrWhiteSpace($remote)) $(if ($remote) { $remote } else { "absente de origin" })

# -----------------------------------------------------------------------------
# 2. Inventaire AVANT
# -----------------------------------------------------------------------------
Log ""; Log ">>> Inventaire avant"
$volsBefore = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" } | Sort-Object)
Log "    volumes : $($volsBefore -join ', ')"
$countsBefore = Psql $COUNTS
Log "    base (users user_roles organizations programs lesson_versions program_releases media_assets enrollments learning_events audit_logs medical_references editorial_decisions) = $countsBefore"
$invBefore = Json (Ops "--inventory")
Log "    objets S3 : $(if ($invBefore) { $invBefore | ConvertTo-Json -Compress } else { 'illisible' })"
$snapBefore = Snap   # empreintes gardées en mémoire, jamais affichées ni journalisées
Log "    empreintes des comptes relevées : $($snapBefore.Count) éléments (en mémoire seulement)"
$rev0 = Psql "SELECT version_num FROM alembic_version"
Result "base_en_0013_une_tete" ($rev0 -eq "0013_assessment_versioning" -and (Psql "SELECT count(*) FROM alembic_version") -eq "1") $rev0

# -----------------------------------------------------------------------------
# 3. Sauvegarde chiffrée et restauration isolée AVANT les tests
# -----------------------------------------------------------------------------
Log ""; Log ">>> Sauvegarde chiffrée vérifiée et restauration isolée avant les tests (scripts\backup-restore-media.ps1)"
$bStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\backup-restore-media.ps1" | Out-Null
$bCode = $LASTEXITCODE
$bj = Get-ChildItem "$logDir\backup-restore-*.json" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $bStart } | Sort-Object LastWriteTime | Select-Object -Last 1
$bk = $null; try { $bk = Get-Content $bj.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $bk = $null }
$bOk = ($bCode -eq 0 -and $bk -and $bk.ok -and $bk.restauration.ok -and $bk.archive_hors_git -and $bk.cle_absente_du_manifeste -and $bk.base_de_travail_inchangee -and "$($bk.restauration.verify_head_detail)" -match '84 tables')
Result "sauvegarde_avant_tests_verifiee_et_restauree" $bOk "code=$bCode archive=$(if ($bk) { $bk.backup.archive } else { '?' }) restauration=$(if ($bk) { $bk.restauration.ok } else { '?' }) verify_head=$(if ($bk) { $bk.restauration.verify_head_detail } else { '?' }) — $(if ($bj) { $bj.Name } else { 'résultat absent' })"
if (-not $bOk) { Log "ARRÊT : sauvegarde non conforme ; aucun test n'est lancé."; [void](Summary); exit 5 }

# -----------------------------------------------------------------------------
# 4. Tests API sur un PostgreSQL de TEST JETABLE (EV-3) et preuve négative
# -----------------------------------------------------------------------------
Log ""; Log ">>> Tests API 2.2.6-b et éditoriaux (PostgreSQL de test jetable, Redis de la pile, aucune écriture applicative)"
docker compose --profile media up -d --wait 2>&1 | Out-Null
$iso = Start-NlIsolatedPostgres -Root $root -AppPgUser $PGU -AppPgDb $PGDB -Network nurselearn_default
Result "cluster_de_test_isole_pret" $iso.Ok "$($iso.Name) $($iso.Error)"
Invoke-NlIsolatedPsql $iso "CREATE DATABASE nl_validation_226b" | Out-Null
$isoEnv = Get-NlIsolatedEnv $iso "nl_validation_226b"
$pyOut = (docker run --rm -v "${root}:/repo" -w /repo/services/api --network nurselearn_default `
    -e "REDIS_URL=redis://:$($envVars['REDIS_PASSWORD'])@redis:6379/0" `
    -e PYTHONDONTWRITEBYTECODE=1 @isoEnv `
    python:3.12-slim sh -c "pip install -q --disable-pip-version-check --root-user-action=ignore -e '.[dev]' && alembic upgrade head && python -m app.seed && DATABASE_URL=postgresql+asyncpg://nl_api:$($iso.ApiPassword)@$($iso.Host):5432/nl_validation_226b python -m pytest -v -rs -p no:cacheprovider -p no:logging tests/api/test_editorial_266b.py tests/api/test_editorial_ui_266a.py tests/api/test_editorial.py tests/api/test_learning.py ; echo NL_PYTEST=`$?" 2>&1 | Out-String)
Stop-NlIsolatedPostgres $iso
Result "cluster_de_test_supprime" (-not ((docker ps -a --format '{{.Names}}' 2>$null) -contains $iso.Name)) $iso.Name
$lines = @($pyOut -split "`n" | Where-Object { $_ -match '^\S+::test_.+? (PASSED|FAILED|SKIPPED|ERROR|XFAIL|XPASS)(\s+\[|\s*$)' } | ForEach-Object { $_.Trim() })
foreach ($l in ($pyOut -split "`n" | Where-Object { $_ -match '^=+ .*(passed|failed|error).* =+$|REFUS \(EV-3\)' })) { Log "    $(Mask $l.Trim())" }
foreach ($l in ($lines | Where-Object { (StatusOf $_) -cne 'PASSED' })) { Log "    $l" }
function FileTests([string]$file) { @($lines | Where-Object { $_ -match [regex]::Escape($file) }) }
function AllPassed([object[]]$set, [int]$min) { $set.Count -ge $min -and @($set | Where-Object { (StatusOf $_) -cne 'PASSED' }).Count -eq 0 }
$own = FileTests 'test_editorial_266b.py'
Result "pytest_2_2_6b" (AllPassed $own 19) "$($own.Count) tests (B1, B2, S-01 à S-13 ; aucun saut admis)"
$conc = @($own | Where-Object { $_ -match 'test_s1[13]_|test_s04_' })
Result "pytest_2_2_6b_concurrence" (AllPassed $conc 5) "$($conc.Count) tests (deux modifications, modification/soumission, abandon, archivage, double soumission, réauthentification)"
$adv = @($own | Where-Object { $_ -match 'test_s0[1569]_|test_s1[02]_|versions_must_match|copy_from_another' })
Result "pytest_2_2_6b_adversariaux" (AllPassed $adv 7) "$($adv.Count) tests (401/403/404, portée, références incohérentes, juridiction, suppression, version archivée)"
Result "pytest_editorial_non_regression" ((AllPassed (FileTests 'test_editorial_ui_266a.py') 13) -and (AllPassed (FileTests 'test_editorial.py') 30) -and (AllPassed (FileTests 'test_learning.py') 11)) "2.2.6-a $((FileTests 'test_editorial_ui_266a.py').Count), éditorial $((FileTests 'test_editorial.py').Count), parcours $((FileTests 'test_learning.py').Count)"

# Preuve négative : la même suite visant VOLONTAIREMENT le cluster applicatif est refusée par la garde AVANT toute
# instruction (lecture seule du catalogue), sans aucune modification de mot de passe ni de rôle.
$fakeToken = New-NlRandomHex 32
$refusal = (docker run --rm -v "${root}:/repo" -w /repo/services/api --network nurselearn_default `
    -e "NL_TEST_ADMIN_DATABASE_URL=postgresql://${PGU}:${PGPW}@postgres:5432/${PGDB}" -e "DATABASE_URL=postgresql+asyncpg://nl_api:${APIPW}@postgres:5432/${PGDB}" `
    -e "NL_TEST_CLUSTER_TOKEN=$fakeToken" -e PYTHONDONTWRITEBYTECODE=1 python:3.12-slim `
    sh -c "pip install -q --disable-pip-version-check --root-user-action=ignore -e '.[dev]' >/dev/null 2>&1 && python -m pytest -q -p no:cacheprovider tests/api/test_editorial_266b.py ; echo NL_GUARD=`$?" 2>&1 | Out-String)
$guardLine = ($refusal -split "`n" | Where-Object { $_ -match 'REFUS \(EV-3\)' } | Select-Object -First 1)
Result "garde_ev3_refuse_le_cluster_applicatif" ($refusal -match 'NL_GUARD=(2|3|4)\b' -and $guardLine -and -not ($refusal -match '\d+ passed')) "$(Mask "$guardLine".Trim())"
Result "comptes_inchanges_apres_preuve_negative" (SnapSame $snapBefore (Snap)) "empreintes comparées en mémoire"

# -----------------------------------------------------------------------------
# 5. Vitest
# -----------------------------------------------------------------------------
Log ""; Log ">>> Vitest (2.2.6-b et éditorial)"
$vScript = 'npm ci --no-audit --no-fund --silent >/dev/null 2>&1; echo NL_CI=$?; npx vitest run tests/module-versions.test.tsx tests/editorial.test.tsx >/tmp/v 2>&1; echo NL_VITEST=$?; grep -E ''Tests '' /tmp/v | sed ''s/^/NL_VT /'''
$v = (docker run --rm -v "${root}:/repo" -v /repo/apps/web/node_modules -w /repo/apps/web -e NO_COLOR=1 -e CI=1 node:22-bookworm sh -c $vScript 2>&1 | Out-String) -replace "\x1b\[[0-9;]*m", ''
$vt = [regex]::Match($v, "NL_VT\s+Tests\s+(\d+) passed"); $vtFail = [regex]::Match($v, "NL_VT\s+Tests\s+.*?(\d+) failed")
Result "vitest_2_2_6b_et_editorial" ([regex]::Match($v, "NL_VITEST=(\d+)").Groups[1].Value -eq "0" -and $vt.Success -and [int]$vt.Groups[1].Value -ge 36 -and -not $vtFail.Success) "réussis=$($vt.Groups[1].Value)"
git checkout -- apps/web/next-env.d.ts 2>$null | Out-Null

# -----------------------------------------------------------------------------
# 6. 13 parcours Playwright + axe 2.2.6-b (pile réelle, données fictives non médicales)
# -----------------------------------------------------------------------------
Log ""; Log ">>> 13 parcours Playwright + axe 2.2.6-b (pile réelle, Google Chrome, FR/EN, bureau et mobile)"
docker compose --profile media up -d --wait --build web 2>&1 | Out-Null
$fx = Join-Path $env:TEMP "nl-e2e-266b-$stamp"
New-Item -ItemType Directory -Force $fx | Out-Null
function SetupPy([string]$cmd) {
    (docker run --rm --network nurselearn_default -v "${root}:/repo" -v "${fx}:/fixtures" -w /repo `
        -e API_URL=http://api:8000 -e "ADMIN_DSN=postgresql://${PGU}:${PGPW}@postgres:5432/${PGDB}" `
        -e FIXTURES_DIR=/fixtures -e PYTHONDONTWRITEBYTECODE=1 `
        python:3.12-slim sh -c "pip install -q --disable-pip-version-check --root-user-action=ignore -e services/api >/dev/null 2>&1 && $cmd" 2>&1 | Out-String)
}
$setupOut = SetupPy "python scripts/e2e_266b_setup.py > /fixtures/266b.json"
$setup = $null
try { $setup = Get-Content (Join-Path $fx "266b.json") -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $setup = $null }
$nAcc = if ($setup) { @($setup.accounts.PSObject.Properties).Count } else { 0 }
Result "preparation_donnees_fictives_non_medicales" ($null -ne $setup -and $nAcc -eq 7 -and @($setup.jurisdictions).Count -eq 2) "comptes=$nAcc juridictions=$(if ($setup) { $setup.jurisdictions -join ',' }) $((($setupOut -split "`n") | Where-Object { $_.Trim() } | Select-Object -Last 1))"
$fixtureSecrets = if ($setup) { @($setup.accounts.PSObject.Properties | ForEach-Object { $_.Value.password; $_.Value.session } | Where-Object { $_ }) } else { @() }
$script:secrets += $fixtureSecrets
# La préparation consomme une part de la limite de débit existante de l'API (300 requêtes/min par adresse) :
# simple attente, la limite n'est ni contournée ni relevée.
Start-Sleep -Seconds 65
$cap = Join-Path $logDir "captures-2.2.6b-$stamp"
New-Item -ItemType Directory -Force $cap | Out-Null
$pwScript = 'npm ci --no-audit --no-fund --silent >/dev/null 2>&1; npx playwright install --with-deps chrome >/dev/null 2>&1; echo NL_CHROME=$?; npx playwright test --project=chrome-266b --reporter=list,json; echo NL_PLAYWRIGHT=$?'
$pw = (docker run --rm --network nurselearn_default -v "${root}:/repo" -v /repo/apps/web/node_modules -v "${fx}:/fixtures" -v "${cap}:/captures" -w /repo/apps/web `
    -e E2E_BASE_URL=http://web:3000 -e E2E_266B_FILE=/fixtures/266b.json -e E2E_CAPTURES=/captures `
    -e CI=1 -e NO_COLOR=1 -e PLAYWRIGHT_JSON_OUTPUT_NAME=/captures/resultats-266b.json node:22-bookworm sh -c $pwScript 2>&1 | Out-String)
$report = $null
try { $report = Get-Content (Join-Path $cap "resultats-266b.json") -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $report = $null }
$specs = @()
function Specs($suite) { foreach ($s in @($suite.specs)) { if ($s) { $script:specs += $s } }; foreach ($c in @($suite.suites)) { if ($c) { Specs $c } } }
if ($report) { foreach ($s in @($report.suites)) { Specs $s } }
foreach ($s in ($specs | Sort-Object title)) {
    # Un parcours SAUTÉ n'est jamais compté comme réussi.
    $states = @($s.tests | ForEach-Object { $_.status })
    $passed = $states.Count -gt 0 -and @($states | Where-Object { $_ -ne 'expected' }).Count -eq 0
    $label = if ($passed) { $s.title } else { "$($s.title) [statut : $(($states | Select-Object -Unique) -join ',')]" }
    Result "e2e_266b_$(($s.title -split ' ')[0])" $passed $label
    if (-not $passed) {
        $err = @($s.tests | ForEach-Object { $_.results } | ForEach-Object { $_.error.message } | Where-Object { $_ }) | Select-Object -First 1
        if ($err) { Log ("      " + (($err -split "`n" | Select-Object -First 3) -join ' | ')) }
    }
}
$st = if ($report) { $report.stats } else { $null }
Result "playwright_13_parcours_2_2_6b_sans_echec_ni_saut" ($st -and [int]$st.expected -eq 13 -and [int]$st.unexpected -eq 0 -and [int]$st.skipped -eq 0 -and [int]$st.flaky -eq 0) "réussis=$($st.expected) échecs=$($st.unexpected) sautés=$($st.skipped) instables=$($st.flaky) chrome=$([regex]::Match($pw, 'NL_CHROME=(\d+)').Groups[1].Value)"
$shots = @(Get-ChildItem $cap -Filter *.png -ErrorAction SilentlyContinue)
$fr = @($shots | Where-Object { $_.Name -match '-fr-' }).Count; $en = @($shots | Where-Object { $_.Name -match '-en-' }).Count
$mob = @($shots | Where-Object { $_.Name -match 'mobile' }).Count; $desk = @($shots | Where-Object { $_.Name -match 'bureau' }).Count
Result "captures_fr_en_bureau_mobile" ($shots.Count -ge 14 -and $fr -ge 8 -and $en -ge 4 -and $mob -ge 4 -and $desk -ge 8) "$($shots.Count) captures (FR $fr, EN $en, bureau $desk, mobile $mob) dans $(Split-Path $cap -Leaf)"
$leak = @()
foreach ($f in (Get-ChildItem $cap -File -Recurse -ErrorAction SilentlyContinue)) {
    $text = [System.Text.Encoding]::UTF8.GetString([System.IO.File]::ReadAllBytes($f.FullName))
    foreach ($s in $script:secrets) { if ($s -and $s.Length -ge 12 -and $text.Contains($s)) { $leak += $f.Name } }
}
Result "captures_et_rapports_sans_secret" ($leak.Count -eq 0) "fichiers=$(@($leak | Select-Object -Unique) -join ',')"
$arch = SetupPy "python scripts/e2e_266b_setup.py --archive /fixtures/266b.json"
$fictPub = Psql $FICTIVE_PUBLISHED
Result "donnees_fictives_closes_par_le_workflow" ($arch -match '"closed"' -and $fictPub -eq "0|0|0") "$((($arch -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 1)) ; publiés (éditions|versions de module|versions de leçon) = $fictPub"
Remove-Item -LiteralPath $fx -Recurse -Force -ErrorAction SilentlyContinue
Result "fichiers_temporaires_retires" (-not (Test-Path -LiteralPath $fx)) "(fichier de préparation : mots de passe et jeton fictifs supprimés)"

# -----------------------------------------------------------------------------
# 7. Non-régression complète (2.3.1 → 2.2.6-a → 2.2.4 → … → 1.2) et audits
# -----------------------------------------------------------------------------
Log ""; Log ">>> Non-régression : scripts\validate-phase2.3.1.ps1 (et toute la chaîne antérieure)"
$regStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\validate-phase2.3.1.ps1" | Out-Null
$reg = Get-ChildItem "$logDir\phase2.3.1-*.log" -ErrorAction SilentlyContinue | Where-Object { $_.CreationTime -ge $regStart } | Sort-Object LastWriteTime | Select-Object -Last 1
if (-not $reg) {
    Result "non_regression_2_3_1_et_anterieures" $false "aucun nouveau journal"
    Result "sauvegarde_worker_arrete_non_redemarre" $false "non exécuté : jamais présenté comme réussi"
} else {
    $summary = Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "^Total : (\d+) contrôles 2\.3\.1.*, (\d+) échec" | Select-Object -Last 1
    $fails = if ($summary) { [int]$summary.Matches[0].Groups[2].Value } else { -1 }
    Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "=> \[FAIL\]" | ForEach-Object { Log "    $($_.Line.Trim())" }
    Result "non_regression_2_3_1_et_anterieures" ($fails -eq 0) "$($summary.Line) — journal $($reg.Name)"
    $bk2 = Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "=> \[(PASS|FAIL)\] sauvegarde_worker_arrete_non_redemarre" | Select-Object -Last 1
    Result "sauvegarde_worker_arrete_non_redemarre" ([bool]($bk2 -and $bk2.Matches[0].Groups[1].Value -eq "PASS")) "$(if ($bk2) { $bk2.Line.Trim() } else { 'ligne absente du journal de ce passage : NON exécuté' })"
    foreach ($k in @("npm_audit", "pip_audit", "sauvegarde_restauration_apres_0013", "restauration_privileges_nl_api_sans_exces", "garde_refuse_le_cluster_applicatif", "non_regression_2_2_6a_et_anterieures")) {
        $hit = Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "=> \[(PASS|FAIL)\] $k" | Select-Object -Last 1
        Result "chaine_$k" ([bool]($hit -and $hit.Matches[0].Groups[1].Value -eq "PASS")) "$(if ($hit) { $hit.Line.Trim() } else { 'ligne absente : NON exécuté' })"
    }
}

# -----------------------------------------------------------------------------
# 8. Intégrité finale
# -----------------------------------------------------------------------------
Log ""; Log ">>> Intégrité finale"
$rev = Psql "SELECT version_num FROM alembic_version"
Result "toujours_0013_une_tete" ($rev -eq "0013_assessment_versioning" -and (Psql "SELECT count(*) FROM alembic_version") -eq "1") $rev
$inv = (Psql $INVENTORY) -split ' '
$tables = Psql $TABLES
Result "schema_84_225_220_135" ($tables -eq "84" -and $inv[0] -eq "225" -and $inv[1] -eq "220" -and $inv[2] -eq "135") "tables=$tables FK=$($inv[0]) index=$($inv[1]) déclencheurs=$($inv[2]) (attendu 84 / 225 / 220 / 135)"
$ev = CountsOf $EVAL17
Result "dix_sept_tables_evaluation_vides" ($ev -eq ((@($EVAL17) | ForEach-Object { "0" }) -join " ")) "[$ev]"
$volsAfter = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" })
$lostVols = @($volsBefore | Where-Object { $_ -notin $volsAfter })
Result "cinq_volumes_aucun_supprime" ($lostVols.Count -eq 0 -and $volsAfter.Count -eq 5) "avant=$($volsBefore.Count) après=$($volsAfter.Count) disparus=$($lostVols -join ',')"
$countsAfter = Psql $COUNTS
$b = "$countsBefore" -split ' '; $a = "$countsAfter" -split ' '
$lost = 0; for ($i = 0; $i -lt $b.Count; $i++) { if ([int64]$a[$i] -lt [int64]$b[$i]) { $lost++ } }
Result "aucune_donnee_preexistante_perdue" ($a.Count -eq 12 -and $lost -eq 0) "avant=[$countsBefore] après=[$countsAfter] (hausses = données fictives des parcours, closes par le workflow, jamais supprimées)"
$invAfter = Json (Ops "--inventory")
$objLost = 0
if ($invBefore -and $invAfter) { foreach ($pp in $invBefore.PSObject.Properties) { if ($pp.Name -ne 'ok' -and [int]$invAfter.($pp.Name) -lt [int]$pp.Value) { $objLost++ } } } else { $objLost = -1 }
Result "aucun_objet_s3_perdu" ($objLost -eq 0) "avant=$($invBefore | ConvertTo-Json -Compress) après=$($invAfter | ConvertTo-Json -Compress)"
$med = Psql "SELECT count(*) FROM program_releases r JOIN programs p ON p.id = r.program_id WHERE p.is_medical AND r.status = 'published'"
Result "aucune_publication_medicale" ($med -eq "0") "éditions médicales publiées = $med"
$pilot = Psql "SELECT status FROM programs WHERE code = 'pab-qc-socle'"
Result "pilote_pab_en_brouillon" ($pilot -eq "draft") $pilot
$snapEnd = Snap
$diffKeys = @(Compare-Object $snapBefore $snapEnd | ForEach-Object { ($_.InputObject -split '\|')[0] } | Sort-Object -Unique)
$scanPw = $envVars['MEDIA_SCANNER_DB_PASSWORD']
$loginOk = @{
    "role:nl_api:verificateur" = ((ApiPsql "SELECT current_user") -eq "nl_api")
    "role:nl_media_scanner:verificateur" = (((docker compose exec -T -e "PGPASSWORD=$scanPw" postgres psql -h 127.0.0.1 -U nl_media_scanner -d $PGDB -X -q -At -c "SELECT current_user" 2>&1) | Out-String).Trim() -eq "nl_media_scanner")
}
$resalted = @($diffKeys | Where-Object { $loginOk.ContainsKey($_) -and $loginOk[$_] })
$unexpected = @($diffKeys | Where-Object { $_ -notin $resalted })
Result "comptes_applicatifs_conformes" ($snapEnd.Count -eq $snapBefore.Count -and $unexpected.Count -eq 0) "$($snapBefore.Count) éléments ; écarts inattendus : $(if ($unexpected.Count) { $unexpected -join ', ' } else { 'aucun' }) ; vérificateurs re-salés (mot de passe inchangé, connexion vérifiée) : $(if ($resalted.Count) { $resalted -join ', ' } else { 'aucun' })"
$scanEnd = Json ((docker compose exec -T media-worker python -m app.workers.media_scan --self-check 2>&1 | ForEach-Object { "$_" }) -join "`n")
Result "worker_antivirus_fonctionnel" ($scanEnd -and "$($scanEnd.signature_version)" -match '^\d+$' -and $scanEnd.identity[0] -eq 'nl_media_scanner') "identité=$(if ($scanEnd) { $scanEnd.identity[0] }) signatures=$(if ($scanEnd) { $scanEnd.signature_version })"
$artificial = Psql "SELECT count(*) FROM media_assets a WHERE a.state = 'clean' AND NOT EXISTS (SELECT 1 FROM media_scan_events e WHERE e.media_id = a.id AND e.result = 'clean')"
Result "aucun_verdict_antivirus_artificiel" ($artificial -eq "0") "médias « clean » sans verdict enregistré : $artificial"
$envLeak = 0
$diff = (git diff origin/main...HEAD 2>$null | Out-String)
foreach ($s in ($script:secrets | Where-Object { $_ -and $_.Length -ge 12 })) { if ($diff.Contains($s)) { $envLeak++ } }
$tracked = (git ls-files 2>$null | Where-Object { $_ -match '(^|/)\.env$|\.pem$|id_rsa|credentials|\.nlbk$' }) -join " "
Result "aucun_secret_dans_git" ($envLeak -eq 0 -and [string]::IsNullOrWhiteSpace($tracked)) "valeurs de .env dans le diff=$envLeak ; fichiers sensibles suivis=$tracked"
$left2 = @(docker ps -a --filter "label=nurselearn.isolated-tests" --format '{{.Names}}' 2>$null)
Result "aucun_conteneur_de_test_restant" ($left2.Count -eq 0) "$($left2 -join ',')"
$remote = (git ls-remote --heads origin $branch 2>&1 | Out-String).Trim()
Result "branche_non_poussee" ([string]::IsNullOrWhiteSpace($remote)) $(if ($remote) { $remote } else { "absente de origin" })

$fail = Summary
if ($fail -gt 0) { exit 1 } else { exit 0 }
