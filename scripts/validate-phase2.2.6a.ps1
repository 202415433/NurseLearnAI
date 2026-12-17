# =============================================================================
# NurseLearn AI — Validation du sous-lot 2.2.6-a (interface éditoriale : relecture, sources, composition)
# Usage (PowerShell, à la racine du dépôt C:\NurseLearnAI-git, branche phase-2.2.6a-editorial-ui) :
#   powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.6a.ps1
#
# 0. CONTRÔLE PRÉALABLE BLOQUANT (scripts\preflight-phase2.2.4.ps1, lecture seule) : mémoire, signatures ClamAV
#    fraîches pour tout le passage, services sains, aucune validation concurrente. En cas d'échec : ARRÊT propre
#    (code 4), aucune modification, rapport ; aucun contournement, aucun seuil abaissé ;
# 1. état Git : branche, copie propre, migrations historiques inchangées, AUCUNE migration ajoutée, fichiers ;
# 2. INVENTAIRE avant tout : volumes, compteurs PostgreSQL, objets S3, tables, rôles et permissions ;
# 3. non-régression COMPLÈTE : scripts\validate-phase2.2.4.ps1 (qui enchaîne 2.2.3-e e3 → … → 1.2 : 24 parcours
#    médias, ClamAV réel et EICAR, R3, D14, diffusion protégée, sauvegarde et restauration isolée ; puis
#    sauvegarde avec échec volontaire, `sauvegarde_worker_arrete_non_redemarre` RÉELLEMENT exécuté, sauvegarde
#    concurrente refusée, pytest complets, Ruff, mypy, Web, 22 parcours apprenant) ;
# 4. tests propres au lot : pytest éditoriaux (M1, M3, M5, E-11, E-14) et Vitest éditorial ;
# 5. données FICTIVES non médicales (scripts/e2e_editorial_setup.py) et 29 parcours éditoriaux Playwright + axe
#    (Google Chrome ; FR/EN ; bureau et mobile) ; captures ; aucun secret ; archivage des éditions fictives ;
# 6. intégrité : inventaires comparés, migration 0012, 79 tables, aucun rôle ni permission ajoutés, aucune
#    publication médicale, aucun contenu fictif publié résiduel, pilote PAB en brouillon, aucun secret dans Git.
# Ne supprime aucun volume ni aucune donnée. Journal : docs\validation-logs\phase2.2.6a-<date>.log
# =============================================================================
$ErrorActionPreference = "Continue"
. "$PSScriptRoot\nl-isolated-postgres.ps1"   # EV-3 : cluster PostgreSQL de test jetable (suites privilégiées)
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = New-Object System.Text.UTF8Encoding $false

$root = (Get-Location).Path
if (-not (Test-Path "$root\compose.yaml")) { Write-Error "Lancer depuis la racine du dépôt (C:\NurseLearnAI-git)."; exit 2 }
if (-not (Test-Path "$root\.env")) { Write-Error ".env absent."; exit 2 }
$logDir = Join-Path $root "docs\validation-logs"
New-Item -ItemType Directory -Force $logDir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $logDir "phase2.2.6a-$stamp.log"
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

Log "NurseLearn AI — validation 2.2.6-a (interface éditoriale) — $(Get-Date -Format o)"

# -----------------------------------------------------------------------------
# 0. Contrôle préalable bloquant (lecture seule)
# -----------------------------------------------------------------------------
Log ""; Log ">>> Contrôle préalable (scripts\preflight-phase2.2.4.ps1, lecture seule)"
$preStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\preflight-phase2.2.4.ps1" | Out-Null
$preCode = $LASTEXITCODE
$pre = Get-ChildItem "$logDir\preflight-2.2.4-*.log" -ErrorAction SilentlyContinue | Where-Object { $_.CreationTime -ge $preStart } | Sort-Object LastWriteTime | Select-Object -Last 1
Result "controle_prealable_conditions_reunies" ($preCode -eq 0) "code=$preCode — journal $(if ($pre) { $pre.Name } else { 'absent' })"
if ($preCode -ne 0) {
    if ($pre) { Select-String -Encoding UTF8 -Path $pre.FullName -Pattern "=> \[FAIL\]|BLOCAGE" | ForEach-Object { Log "    $($_.Line.Trim())" } }
    Log ""
    Log "ARRÊT PROPRE : le contrôle préalable bloque (mémoire, signatures ClamAV, service ou validation concurrente)."
    Log "Aucune modification n'a été faite : pas de reconstruction, pas de test, aucune donnée touchée."
    Log "Corriger la cause indiquée ci-dessus (sans abaisser aucun seuil), puis relancer ce script. Journal : $log"
    exit 4
}

# -----------------------------------------------------------------------------
# 1. État Git
# -----------------------------------------------------------------------------
$branch = git branch --show-current 2>$null
Log "Git : $branch @ $(git rev-parse --short HEAD 2>$null)"
$later = $branch -match '^phase-2\.(3\.1-|2\.6b-)'       # enchaîné par validate-phase2.3.1.ps1 (0013 contrôlée là), puis 2.2.6-b
Result "branche_2_2_6a" ($branch -like "phase-2.2.6a*" -or $later) $branch
$dirty = (git status --porcelain --untracked-files=no 2>$null | Where-Object { $_ -notmatch 'docs/validation-logs' }) -join " "
Result "git_sans_modification_locale" ([string]::IsNullOrWhiteSpace($dirty)) $dirty
$hist = (git diff --diff-filter=MD --name-only origin/main...HEAD -- database/schema services/api/alembic/versions 2>$null) -join " "
Result "migrations_historiques_inchangees" ([string]::IsNullOrWhiteSpace($hist)) $hist
$added = (git diff --diff-filter=A --name-only origin/main...HEAD -- database/schema services/api/alembic/versions 2>$null) -join " "
$only0013 = "database/schema/0013_assessment_versioning.sql database/schema/0013_assessment_versioning_down.sql services/api/alembic/versions/0013_assessment_versioning.py"
Result "aucune_migration_ajoutee" ([string]::IsNullOrWhiteSpace($added) -or ($later -and $added -eq $only0013)) $added
$files = @(
    "apps\web\app\[locale]\edition\relecture\page.tsx", "apps\web\app\[locale]\edition\relecture\[kind]\[id]\page.tsx",
    "apps\web\app\[locale]\edition\relecture\[kind]\[id]\comparer\page.tsx", "apps\web\app\[locale]\edition\sources\page.tsx",
    "apps\web\app\[locale]\edition\sources\nouvelle\page.tsx", "apps\web\app\[locale]\edition\sources\[id]\page.tsx",
    "apps\web\app\[locale]\edition\programmes\page.tsx", "apps\web\app\[locale]\edition\programmes\[id]\page.tsx",
    "apps\web\app\[locale]\edition\editions\[id]\page.tsx", "apps\web\components\edition\EditorialUi.tsx",
    "apps\web\lib\editorial.ts", "apps\web\lib\editorial-actions.ts", "apps\web\lib\i18n-edition.ts",
    "apps\web\tests\editorial.test.tsx", "apps\web\e2e\edition.spec.ts", "scripts\e2e_editorial_setup.py",
    "services\api\tests\api\test_editorial_ui_266a.py", "docs\PHASE2.2.6A-PLAN.md", "docs\VALIDATION-PHASE2.2.6A.md"
)
$missing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_)) })
Result "fichiers_2_2_6a_presents" ($missing.Count -eq 0) "absents=$($missing -join ',')"

$envVars = ReadEnv
foreach ($k in $envVars.Keys) { if ($k -match 'PASSWORD|SECRET|SIGNING|TOKEN|API_KEY' -and $envVars[$k]) { $script:secrets += $envVars[$k] } }
$PGU = $envVars['POSTGRES_USER']; if (-not $PGU) { $PGU = "nurselearn" }
$PGDB = $envVars['POSTGRES_DB']; if (-not $PGDB) { $PGDB = "nurselearn" }
$PGPW = $envVars['POSTGRES_PASSWORD']
function Psql([string]$sql, [string]$db = $PGDB) { (docker compose exec -T postgres psql -U $PGU -d $db -X -q -At -c $sql 2>&1 | ForEach-Object { "$_" }) -join " " }
function Ops([string]$opt) { (docker compose run --rm --no-deps -T s3-init python -m app.ops.s3_provision $opt 2>&1 | ForEach-Object { "$_" }) -join "`n" }
$COUNTS = "SELECT (SELECT count(*) FROM users) || ' ' || (SELECT count(*) FROM user_roles) || ' ' || (SELECT count(*) FROM organizations) || ' ' || (SELECT count(*) FROM programs) || ' ' || (SELECT count(*) FROM lesson_versions) || ' ' || (SELECT count(*) FROM program_releases) || ' ' || (SELECT count(*) FROM media_assets) || ' ' || (SELECT count(*) FROM enrollments) || ' ' || (SELECT count(*) FROM learning_events) || ' ' || (SELECT count(*) FROM audit_logs) || ' ' || (SELECT count(*) FROM medical_references) || ' ' || (SELECT count(*) FROM editorial_decisions)"
$TABLES = "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename <> 'alembic_version'"
$ROLES_PERMS = "SELECT (SELECT count(*) FROM roles) || ' ' || (SELECT count(*) FROM permissions) || ' ' || (SELECT count(*) FROM role_permissions) || ' ' || (SELECT count(*) FROM pg_roles WHERE rolname LIKE 'nl\_%')"
$FICTIVE_PUBLISHED = "SELECT (SELECT count(*) FROM program_releases r JOIN programs p ON p.id = r.program_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND r.status = 'published') || '|' || (SELECT count(DISTINCT mv.id) FROM programs p JOIN program_releases r ON r.program_id = p.id JOIN program_release_modules m ON m.release_id = r.id JOIN module_versions mv ON mv.id = m.module_version_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND mv.status = 'published' AND NOT nl_module_version_in_published_release(mv.id)) || '|' || (SELECT count(DISTINCT lv.id) FROM programs p JOIN program_releases r ON r.program_id = p.id CROSS JOIN LATERAL nl_release_lessons(r.id) x JOIN lesson_versions lv ON lv.id = x.lesson_version_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND lv.status = 'published' AND NOT nl_lesson_version_in_published_release(lv.id))"

# -----------------------------------------------------------------------------
# 2. Inventaire AVANT
# -----------------------------------------------------------------------------
Log ""; Log ">>> Inventaire avant validation"
$volsBefore = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" } | Sort-Object)
Log "    volumes : $($volsBefore -join ', ')"
docker compose up -d --wait postgres s3 2>&1 | Out-Null
$countsBefore = Psql $COUNTS
$tablesBefore = Psql $TABLES
$rpBefore = Psql $ROLES_PERMS
Log "    base (users user_roles organizations programs lesson_versions program_releases media_assets enrollments learning_events audit_logs medical_references editorial_decisions) = $countsBefore"
Log "    tables = $tablesBefore ; rôles applicatifs, permissions, attributions, rôles PostgreSQL = $rpBefore"
$invBefore = Json (Ops "--inventory")
Log "    objets S3 : $(if ($invBefore) { $invBefore | ConvertTo-Json -Compress } else { 'illisible' })"

# -----------------------------------------------------------------------------
# 3. Non-régression complète (2.2.4 → 2.2.3-e e3 → … → 1.2)
# -----------------------------------------------------------------------------
Log ""; Log ">>> Non-régression : scripts\validate-phase2.2.4.ps1 (et toute la chaîne antérieure)"
$regStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\validate-phase2.2.4.ps1" | Out-Null
$reg = Get-ChildItem "$logDir\phase2.2.4-*.log" | Where-Object { $_.CreationTime -ge $regStart } | Sort-Object LastWriteTime | Select-Object -Last 1
if (-not $reg) {
    Result "non_regression_2_2_4_et_anterieures" $false "aucun nouveau journal"
    Result "sauvegarde_worker_arrete_non_redemarre" $false "non exécuté (journal 2.2.4 absent) : jamais présenté comme réussi"
} else {
    $summary = Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "^Total : (\d+) contrôles 2\.2\.4.*, (\d+) échec" | Select-Object -Last 1
    $fails = if ($summary) { [int]$summary.Matches[0].Groups[2].Value } else { -1 }
    Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "=> \[FAIL\]" | ForEach-Object { Log "    $($_.Line.Trim())" }
    Result "non_regression_2_2_4_et_anterieures" ($fails -eq 0) "$($summary.Line) — journal $($reg.Name)"
    # Le contrôle de sauvegarde en attente : RÉELLEMENT exécuté dans CE passage (ligne du journal de ce passage).
    $bk = Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "=> \[(PASS|FAIL)\] sauvegarde_worker_arrete_non_redemarre" | Select-Object -Last 1
    Result "sauvegarde_worker_arrete_non_redemarre" ([bool]($bk -and $bk.Matches[0].Groups[1].Value -eq "PASS")) "$(if ($bk) { $bk.Line.Trim() } else { 'ligne absente du journal de ce passage : NON exécuté' })"
    foreach ($l in (Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "playwright_22_parcours|non_regression_2_2_3e|clamav_signatures_fraiches|pytest_sans_echec|web_vitest|web_build|sauvegarde_echec_volontaire|sauvegarde_concurrente|verify_head_79" | ForEach-Object { $_.Line.Trim() })) { Log "    $l" }
    $sub = Get-ChildItem "$logDir\phase2.2.3e-*.log" | Where-Object { $_.CreationTime -ge $regStart } | Sort-Object LastWriteTime | Select-Object -Last 1
    if ($sub) { foreach ($l in (Select-String -Encoding UTF8 -Path $sub.FullName -Pattern "playwright_24_parcours|restauration_isolee_conforme|eicar|non_regression_2_2_3d" | ForEach-Object { $_.Line.Trim() })) { Log "    $l" } }
}

# -----------------------------------------------------------------------------
# 4. Tests propres au lot : pytest éditoriaux et Vitest éditorial
# -----------------------------------------------------------------------------
Log ""; Log ">>> Tests propres à 2.2.6-a : pytest éditoriaux (PostgreSQL et Redis réels) et Vitest éditorial"
docker compose --profile media up -d --wait 2>&1 | Out-Null
# EV-3 : suites privilégiées (migrations, rôles de cluster) sur un PostgreSQL de TEST JETABLE, jamais sur celui
# de la pile ; garde fail-closed testing/nl_test_isolation.py (marqueur, identifiant système, base applicative).
$iso = Start-NlIsolatedPostgres -Root $root -AppPgUser $PGU -AppPgDb $PGDB -Network nurselearn_default
Result "cluster_de_test_isole_pret" $iso.Ok "$($iso.Name) $($iso.Error)"
Invoke-NlIsolatedPsql $iso "CREATE DATABASE nl_validation_226a" | Out-Null
$isoEnv = Get-NlIsolatedEnv $iso "nl_validation_226a"
$pyOut = (docker run --rm -v "${root}:/repo" -w /repo/services/api --network nurselearn_default `
    -e "REDIS_URL=redis://:$($envVars['REDIS_PASSWORD'])@redis:6379/0" `
    -e PYTHONDONTWRITEBYTECODE=1 @isoEnv `
    python:3.12-slim sh -c "pip install -q --disable-pip-version-check --root-user-action=ignore -e '.[dev]' && alembic upgrade head && python -m app.seed && DATABASE_URL=postgresql+asyncpg://nl_api:$($iso.ApiPassword)@$($iso.Host):5432/nl_validation_226a python -m pytest -v -rs -p no:cacheprovider -p no:logging tests/api/test_editorial_ui_266a.py tests/api/test_editorial.py ; echo NL_PYTEST=`$?" 2>&1 | Out-String)
Stop-NlIsolatedPostgres $iso
$status = ' (PASSED|FAILED|SKIPPED|ERROR|XFAIL|XPASS)(\s+\[|\s*$)'
function StatusOf([string]$l) { $m = [regex]::Match($l, $status); if ($m.Success) { $m.Groups[1].Value } else { '' } }
$lines = @($pyOut -split "`n" | Where-Object { $_ -match '^\S+::test_.+? (PASSED|FAILED|SKIPPED|ERROR|XFAIL|XPASS)(\s+\[|\s*$)' } | ForEach-Object { $_.Trim() })
foreach ($l in ($lines | Where-Object { (StatusOf $_) -cne 'PASSED' })) { Log "    $l" }
$own = @($lines | Where-Object { $_ -match 'test_editorial_ui_266a\.py' })
$ownOk = $own.Count -ge 13 -and @($own | Where-Object { (StatusOf $_) -cne 'PASSED' }).Count -eq 0
Result "pytest_2_2_6a_m1_m3_m5_e11_e14" $ownOk "$($own.Count) tests (M1 filtres, M3 contrôles sans effet de bord, M5 filtres, E-11 cycle, E-14 juridiction)"
$edi = @($lines | Where-Object { $_ -match 'test_editorial\.py' })
Result "pytest_editorial_non_regression" ($edi.Count -ge 30 -and @($edi | Where-Object { (StatusOf $_) -cne 'PASSED' }).Count -eq 0) "$($edi.Count) tests (API éditoriale 2.2.2-b et suivantes)"
$vScript = 'npm ci --no-audit --no-fund --silent >/dev/null 2>&1; echo NL_CI=$?; npx vitest run tests/editorial.test.tsx >/tmp/v 2>&1; echo NL_VITEST=$?; grep -E ''Tests '' /tmp/v | sed ''s/^/NL_VT /'''
$v = (docker run --rm -v "${root}:/repo" -v /repo/apps/web/node_modules -w /repo/apps/web -e NO_COLOR=1 -e CI=1 node:22-bookworm sh -c $vScript 2>&1 | Out-String) -replace "\x1b\[[0-9;]*m", ''
$vt = [regex]::Match($v, "NL_VT\s+Tests\s+(\d+) passed"); $vtFail = [regex]::Match($v, "NL_VT\s+Tests\s+.*?(\d+) failed")
Result "vitest_editorial" ([regex]::Match($v, "NL_VITEST=(\d+)").Groups[1].Value -eq "0" -and $vt.Success -and [int]$vt.Groups[1].Value -ge 18 -and -not $vtFail.Success) "réussis=$($vt.Groups[1].Value)"
git checkout -- apps/web/next-env.d.ts 2>$null | Out-Null

# -----------------------------------------------------------------------------
# 5. 29 parcours éditoriaux Playwright + axe (pile réelle, données fictives non médicales)
# -----------------------------------------------------------------------------
Log ""; Log ">>> 29 parcours éditoriaux Playwright + axe (pile réelle, Google Chrome, FR/EN, bureau et mobile)"
docker compose --profile media up -d --wait --build web 2>&1 | Out-Null
$fx = Join-Path $env:TEMP "nl-e2e-editorial-$stamp"
New-Item -ItemType Directory -Force $fx | Out-Null
function SetupPy([string]$cmd) {
    (docker run --rm --network nurselearn_default -v "${root}:/repo" -v "${fx}:/fixtures" -w /repo `
        -e API_URL=http://api:8000 -e "ADMIN_DSN=postgresql://${PGU}:${PGPW}@postgres:5432/${PGDB}" `
        -e FIXTURES_DIR=/fixtures -e PYTHONDONTWRITEBYTECODE=1 `
        python:3.12-slim sh -c "pip install -q --disable-pip-version-check --root-user-action=ignore -e services/api >/dev/null 2>&1 && $cmd" 2>&1 | Out-String)
}
$setupOut = SetupPy "python scripts/e2e_editorial_setup.py > /fixtures/editorial.json"
$setup = $null
try { $setup = Get-Content (Join-Path $fx "editorial.json") -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $setup = $null }
$nAcc = if ($setup) { @($setup.accounts.PSObject.Properties).Count } else { 0 }
Result "preparation_donnees_fictives_non_medicales" ($null -ne $setup -and $nAcc -eq 7 -and $setup.releases.medical) "comptes=$nAcc $((($setupOut -split "`n") | Where-Object { $_.Trim() } | Select-Object -Last 1))"
$fixtureSecrets = if ($setup) { @($setup.accounts.PSObject.Properties | ForEach-Object { $_.Value.password; $_.Value.session } | Where-Object { $_ }) } else { @() }
$script:secrets += $fixtureSecrets
$cap = Join-Path $logDir "captures-2.2.6a-$stamp"
New-Item -ItemType Directory -Force $cap | Out-Null
$pwScript = 'npm ci --no-audit --no-fund --silent >/dev/null 2>&1; npx playwright install --with-deps chrome >/dev/null 2>&1; echo NL_CHROME=$?; npx playwright test --project=chrome-editorial --reporter=list,json; echo NL_PLAYWRIGHT=$?'
$pw = (docker run --rm --network nurselearn_default -v "${root}:/repo" -v /repo/apps/web/node_modules -v "${fx}:/fixtures" -v "${cap}:/captures" -w /repo/apps/web `
    -e E2E_BASE_URL=http://web:3000 -e E2E_EDITORIAL_FILE=/fixtures/editorial.json -e E2E_CAPTURES=/captures `
    -e CI=1 -e NO_COLOR=1 -e PLAYWRIGHT_JSON_OUTPUT_NAME=/captures/resultats-edition.json node:22-bookworm sh -c $pwScript 2>&1 | Out-String)
$report = $null
try { $report = Get-Content (Join-Path $cap "resultats-edition.json") -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $report = $null }
$specs = @()
function Specs($suite) { foreach ($s in @($suite.specs)) { if ($s) { $script:specs += $s } }; foreach ($c in @($suite.suites)) { if ($c) { Specs $c } } }
if ($report) { foreach ($s in @($report.suites)) { Specs $s } }
foreach ($s in ($specs | Sort-Object title)) {
    # Un parcours SAUTÉ n'est jamais compté comme réussi : seul le statut « expected » de chaque exécution compte.
    $states = @($s.tests | ForEach-Object { $_.status })
    $passed = $states.Count -gt 0 -and @($states | Where-Object { $_ -ne 'expected' }).Count -eq 0
    $label = if ($passed) { $s.title } else { "$($s.title) [statut : $(($states | Select-Object -Unique) -join ',')]" }
    Result "e2e_edition_$(($s.title -split ' ')[0])" $passed $label
    if (-not $passed) {
        $err = @($s.tests | ForEach-Object { $_.results } | ForEach-Object { $_.error.message } | Where-Object { $_ }) | Select-Object -First 1
        if ($err) { Log ("      " + (($err -split "`n" | Select-Object -First 3) -join ' | ')) }
    }
}
$st = if ($report) { $report.stats } else { $null }
Result "playwright_29_parcours_editoriaux_sans_echec_ni_saut" ($st -and [int]$st.expected -eq 29 -and [int]$st.unexpected -eq 0 -and [int]$st.skipped -eq 0 -and [int]$st.flaky -eq 0) "réussis=$($st.expected) échecs=$($st.unexpected) sautés=$($st.skipped) instables=$($st.flaky) chrome=$([regex]::Match($pw, 'NL_CHROME=(\d+)').Groups[1].Value)"
$shots = @(Get-ChildItem $cap -Filter *.png -ErrorAction SilentlyContinue)
$fr = @($shots | Where-Object { $_.Name -match '-fr\.png$' }).Count; $en = @($shots | Where-Object { $_.Name -match '-en\.png$' }).Count; $mob = @($shots | Where-Object { $_.Name -match 'mobile' }).Count
Result "captures_fr_en_bureau_mobile" ($shots.Count -ge 12 -and $fr -ge 6 -and $en -ge 2 -and $mob -ge 2) "$($shots.Count) captures (FR $fr, EN $en, mobile $mob) dans $(Split-Path $cap -Leaf)"
$leak = @()
foreach ($f in (Get-ChildItem $cap -File -Recurse -ErrorAction SilentlyContinue)) {
    $text = [System.Text.Encoding]::UTF8.GetString([System.IO.File]::ReadAllBytes($f.FullName))
    foreach ($s in $script:secrets) { if ($s -and $s.Length -ge 12 -and $text.Contains($s)) { $leak += $f.Name } }
}
Result "captures_et_rapports_sans_secret" ($leak.Count -eq 0) "fichiers=$(@($leak | Select-Object -Unique) -join ',')"
$arch = SetupPy "python scripts/e2e_editorial_setup.py --archive /fixtures/editorial.json"
$fictPub = Psql $FICTIVE_PUBLISHED
Result "editions_fictives_archivees" ($arch -match '"archived"' -and $fictPub -eq "0|0|0") "$((($arch -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 1)) ; publiés (éditions|versions de module|versions de leçon) = $fictPub"
Remove-Item -LiteralPath $fx -Recurse -Force -ErrorAction SilentlyContinue
Result "fichiers_temporaires_retires" (-not (Test-Path -LiteralPath $fx)) "(fichier de préparation : mots de passe et jeton fictifs supprimés)"

# -----------------------------------------------------------------------------
# 6. Intégrité
# -----------------------------------------------------------------------------
Log ""; Log ">>> Intégrité"
$volsAfter = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" })
$lostVols = @($volsBefore | Where-Object { $_ -notin $volsAfter })
Result "aucun_volume_supprime" ($lostVols.Count -eq 0) "avant=$($volsBefore.Count) après=$($volsAfter.Count) disparus=$($lostVols -join ',')"
$countsAfter = Psql $COUNTS
$b = "$countsBefore" -split ' '; $a = "$countsAfter" -split ' '
$lost = 0; for ($i = 0; $i -lt $b.Count; $i++) { if ([int64]$a[$i] -lt [int64]$b[$i]) { $lost++ } }
Result "aucune_donnee_perdue" ($a.Count -eq 12 -and $lost -eq 0) "avant=[$countsBefore] après=[$countsAfter]"
$invAfter = Json (Ops "--inventory")
$objLost = 0
if ($invBefore -and $invAfter) { foreach ($p in $invBefore.PSObject.Properties) { if ($p.Name -ne 'ok' -and [int]$invAfter.($p.Name) -lt [int]$p.Value) { $objLost++ } } } else { $objLost = -1 }
Result "aucun_objet_s3_perdu" ($objLost -eq 0) "avant=$($invBefore | ConvertTo-Json -Compress) après=$($invAfter | ConvertTo-Json -Compress)"
$rev = Psql "SELECT version_num FROM alembic_version"
Result "migration_toujours_0012" ($rev -eq "0012_enrollment_learning_journey" -or ($later -and $rev -eq "0013_assessment_versioning")) $rev
$tablesAfter = Psql $TABLES
$expT = if ($later) { "84" } else { "79" }
Result "toujours_79_tables" ($tablesBefore -eq $expT -and $tablesAfter -eq $expT) "avant=$tablesBefore après=$tablesAfter"
$rpAfter = Psql $ROLES_PERMS
Result "aucun_role_ni_permission_ajoutes" ($rpAfter -eq $rpBefore) "avant=[$rpBefore] après=[$rpAfter] (rôles applicatifs, permissions, attributions, rôles PostgreSQL)"
$med = Psql "SELECT count(*) FROM program_releases r JOIN programs p ON p.id = r.program_id WHERE p.is_medical AND r.status = 'published'"
Result "aucune_publication_medicale" ($med -eq "0") "éditions médicales publiées = $med"
Result "aucun_contenu_fictif_publie_residuel" ($fictPub -eq "0|0|0") $fictPub
$pilot = Psql "SELECT status FROM programs WHERE code = 'pab-qc-socle'"
Result "pilote_pab_en_brouillon" ($pilot -eq "draft") $pilot
$envLeak = @()
$diff = (git diff origin/main...HEAD 2>$null | Out-String)
foreach ($s in ($script:secrets | Where-Object { $_ -and $_.Length -ge 12 })) { if ($diff.Contains($s)) { $envLeak += "***" } }
$tracked = (git ls-files 2>$null | Where-Object { $_ -match '(^|/)\.env$|\.pem$|id_rsa|credentials' }) -join " "
Result "aucun_secret_dans_git" ($envLeak.Count -eq 0 -and [string]::IsNullOrWhiteSpace($tracked)) "valeurs de .env dans le diff=$($envLeak.Count) ; fichiers sensibles suivis=$tracked"
$presign = (git grep -n -E "generate_presigned|presigned_url|PublicRead|public-read" -- services apps 2>$null | Where-Object { $_ -notmatch 'tests/' }) -join " "
Result "aucune_url_publique_ni_presignee" ([string]::IsNullOrWhiteSpace($presign)) $presign

Log ""; Log "================ SYNTHÈSE 2.2.6-a ================"
$fail = 0
foreach ($k in $results.Keys) { $tag = if ($results[$k]) { "PASS" } else { "FAIL"; $fail++ }; Log ("{0,-58} {1}" -f $k, $tag) }
Log ("Total : {0} contrôles 2.2.6-a (+ non-régression 2.2.4, 2.2.3-e e3, 2.2.3-d, R3, D14, 2.2.3-c, 2.2.3-b, 2.2.3-a, 2.2.2-c, 2.2.2-b, 2.2.2-a, 2.2.1, 2.1, 1.2), {1} échec(s)" -f $results.Count, $fail)
Log "Journal : $log"
if ($fail -gt 0) { exit 1 } else { exit 0 }
