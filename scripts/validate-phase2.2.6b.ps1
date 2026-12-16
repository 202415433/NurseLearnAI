# =============================================================================
# NurseLearn AI — Validation de la Phase 2.2.6-b (composition des versions de module, archivage et abandon)
# Usage (PowerShell 5.1, racine du dépôt C:\NurseLearnAI-git, branche phase-2.2.6b-module-composition, pile démarrée) :
#   powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.6b.ps1
#
# Aucune migration, aucun endpoint, aucune dépendance : la phase ne modifie que l'interface Web, des tests et des
# scripts. Ordre (révisé le 2026-12-15 après le premier passage : la chaîne lourde passe AVANT Chrome et Node) :
#  1. contrôles préalables BLOQUANTS (lecture seule) : scripts\preflight-phase2.2.4.ps1 (10 services, aucune
#     validation concurrente, signatures ClamAV chargées = disque, âge + 5 h < 47 h, soit âge < 42 h) PLUS mémoire
#     disponible ≥ 2,5 Go, disque ≥ 15 Go ; état Git et périmètre ;
#  2. inventaire initial (volumes, compteurs, objets S3, 17 tables d'évaluation ; empreintes des comptes, niveau A,
#     gardées en mémoire, jamais journalisées) ;
#  3-5. sauvegarde chiffrée, restauration isolée vérifiée, nettoyage vérifié des ressources temporaires de restauration ;
#  6. vérification des services (10/10) ;
#  7. mémoire : mesure toutes les 30 s, 10 min au plus, seuil 2,5 Go (unité du contrôle préalable : Go = octets / 1024³,
#     une décimale) ; insuffisante → chaîne et tests BLOQUÉS (jamais lancés de force) ;
#  8. ClamAV revérifié après l'attente : version disque, version chargée par clamd, version du worker, date de
#     génération, âge + 5 h < 47 h (politique existante ; limite applicative de 48 h inchangée) ;
#  9. chaîne complète : scripts\validate-phase2.3.1.ps1 (2.3.1 → 2.2.6-a → 2.2.4 → 2.2.3-e … → 1.2, audits npm et pip,
#     sauvegarde/restauration après 0013, `sauvegarde_worker_arrete_non_redemarre`, garde EV-3) ;
# 10. tests propres à 2.2.6-b (après une nouvelle attente mémoire) : pytest sur PostgreSQL de TEST JETABLE (EV-3),
#     preuve négative isolée (niveau B : empreintes strictement égales juste avant et juste après), Vitest,
#     13 parcours Playwright + axe ;
# 11. clôture des données fictives par le workflow (inventaire en lecture seule d'abord ; aucune suppression) ;
# 12. intégrité finale (niveau A des comptes : changements de vérificateurs documentés à part, connexion vérifiée).
# Résultats : PASS (exécuté, réussi), FAIL (exécuté, échoué), BLOCKED (non exécuté : prérequis non satisfait ; jamais
# compté comme réussi). La validation n'est réussie que sans aucun FAIL ni BLOCKED.
# Codes de sortie : 0 réussite ; 1 au moins un FAIL ; 4 au moins un BLOCKED (sans FAIL).
# Ne supprime aucun volume ni aucune donnée préexistante ; ne modifie ni Windows, ni WSL, ni la configuration Docker ;
# n'arrête aucun processus de l'utilisateur. Journal : docs\validation-logs\phase2.2.6b-<date>.log (hors Git).
# =============================================================================
$ErrorActionPreference = "Continue"
. "$PSScriptRoot\nl-isolated-postgres.ps1"   # EV-3 : cluster PostgreSQL de test jetable
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = New-Object System.Text.UTF8Encoding $false

$BRANCH = "phase-2.2.6b-module-composition"
$MIN_AVAILABLE_GB = 2.5     # exigence 2.2.6-b (le contrôle préalable 2.2.4 garde son propre seuil de 2 Go)
$MIN_DISK_GB = 15
$MAX_SIG_AGE_H = 42         # âge + 5 h < 47 h (politique existante)
$RUN_MARGIN_H = 5
$TEST_MAX_AGE_H = 47
$MEMORY_WAIT_S = 600
$MEMORY_STEP_S = 30

# ----------------------------------------------------------------------------- fonctions (testables isolément)
function Get-NlAvailableGB {
    # Même mesure et même unité que scripts\preflight-phase2.2.4.ps1 (mémoire physique disponible, Go, 1 décimale).
    [math]::Round((Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory).AvailableBytes / 1GB, 1)
}

function Wait-NlMemory {
    # Mesure immédiate puis toutes les $Step s, au plus $Max s. Ne libère RIEN : se contente d'attendre et de mesurer.
    param([double]$MinGB, [int]$Max, [int]$Step, [scriptblock]$Measure, [scriptblock]$Sleep, [scriptblock]$Clock)
    $samples = @()
    $start = & $Clock
    while ($true) {
        $gb = [double](& $Measure)
        $now = & $Clock
        $elapsed = [int](($now - $start).TotalSeconds)
        $samples += "{0} (+{1} s) : {2} Go" -f $now.ToString("HH:mm:ss"), $elapsed, $gb
        if ($gb -ge $MinGB) { return [pscustomobject]@{ Ok = $true; Last = $gb; Samples = $samples; Elapsed = $elapsed } }
        if ($elapsed + $Step -gt $Max) { return [pscustomobject]@{ Ok = $false; Last = $gb; Samples = $samples; Elapsed = $elapsed } }
        & $Sleep $Step
    }
}

function Get-NlBlockCause([string[]]$failed) {
    # Cause d'un refus de contrôle préalable, d'après les noms des contrôles en échec (du plus spécifique au plus général).
    if (@($failed | Where-Object { $_ -match 'memoire' }).Count) { return "mémoire insuffisante" }
    if (@($failed | Where-Object { $_ -match 'signatures_chargees_egales_disque|signatures_coherentes' }).Count) { return "incohérence des signatures ClamAV (disque, clamd, worker)" }
    if (@($failed | Where-Object { $_ -match 'signatures_' }).Count) { return "signatures ClamAV trop anciennes" }
    if (@($failed | Where-Object { $_ -match 'service|_disponible|_sain|socket' }).Count) { return "service indisponible" }
    if (@($failed | Where-Object { $_ -match 'pytest|vitest|e2e_|playwright' }).Count) { return "échec d'un test" }
    return "autre erreur du dispositif de validation"
}

function Get-NlTally($table) {
    # Décompte PASS / FAIL / BLOCKED ; la validation n'est réussie que sans FAIL ni BLOCKED.
    $v = @($table.Values)
    $p = @($v | Where-Object { $_ -eq 'PASS' }).Count
    $f = @($v | Where-Object { $_ -eq 'FAIL' }).Count
    $b = @($v | Where-Object { $_ -eq 'BLOCKED' }).Count
    $code = if ($f -gt 0) { 1 } elseif ($b -gt 0) { 4 } else { 0 }
    return [pscustomobject]@{ Total = $v.Count; Pass = $p; Fail = $f; Blocked = $b; Ok = ($f -eq 0 -and $b -eq 0 -and $v.Count -gt 0); Code = $code }
}

function Compare-NlSnap($before, $after, [hashtable]$loginOk) {
    # Niveau A : seuls les vérificateurs de mot de passe dont la connexion est vérifiée peuvent différer (re-salage par
    # le provisionnement au redémarrage de la pile) ; tout autre écart (attributs, privilèges, appartenances, ACL) est
    # inattendu. Les valeurs ne sont jamais rendues : seulement les clés.
    $diffKeys = @(Compare-Object @($before) @($after) | ForEach-Object { ($_.InputObject -split '\|')[0] } | Sort-Object -Unique)
    $resalted = @($diffKeys | Where-Object { $_ -match ':verificateur$' -and $loginOk.ContainsKey($_) -and $loginOk[$_] })
    $unexpected = @($diffKeys | Where-Object { $_ -notin $resalted })
    return [pscustomobject]@{
        Same = (@($before).Count -gt 0 -and $diffKeys.Count -eq 0)
        CountOk = (@($before).Count -gt 0 -and @($before).Count -eq @($after).Count)
        Resalted = $resalted; Unexpected = $unexpected
    }
}

function Test-NlSnapStrict($before, $after) {
    # Niveau B : égalité STRICTE (aucune tolérance, même pour un vérificateur).
    (@($before).Count -gt 0) -and (@($before).Count -eq @($after).Count) -and (@(Compare-Object @($before) @($after)).Count -eq 0)
}

# Bibliothèque seule (tests ciblés du dispositif) : rien n'est exécuté au-delà des définitions.
if ($env:NL_VALIDATION_LIBRARY_ONLY -eq "1") { return }

# ----------------------------------------------------------------------------- exécution
$root = (Get-Location).Path
if (-not (Test-Path "$root\compose.yaml")) { Write-Error "Lancer depuis la racine du dépôt (C:\NurseLearnAI-git)."; exit 2 }
if (-not (Test-Path "$root\.env")) { Write-Error ".env absent."; exit 2 }
$logDir = Join-Path $root "docs\validation-logs"
New-Item -ItemType Directory -Force $logDir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $logDir "phase2.2.6b-$stamp.log"
$results = [ordered]@{}
$secrets = @()
$runStart = Get-Date

function Mask([string]$text) { foreach ($s in $script:secrets) { if ($s -and $s.Length -ge 6) { $text = $text.Replace($s, "***") } }; return $text }
function Log([string]$msg) { $line = Mask $msg; Write-Host $line; Add-Content -Path $script:log -Value $line -Encoding UTF8 }
function Result([string]$name, [bool]$ok, [string]$detail = "") {
    $tag = if ($ok) { "PASS" } else { "FAIL" }
    $script:results[$name] = $tag
    Log "    => [$tag] $name $detail"
}
function Blocked([string]$name, [string]$reason) {
    $script:results[$name] = "BLOCKED"
    Log "    => [BLOCKED] $name non exécuté : $reason"
}
function ReadEnv {
    $vars = @{}
    Get-Content "$root\.env" | Where-Object { $_ -match '^\s*[A-Z0-9_]+=' } | ForEach-Object { $k, $v = $_ -split '=', 2; $vars[$k.Trim()] = $v.Trim() }
    return $vars
}
function Json([string]$raw) { try { return (($raw -split "`n" | Where-Object { $_ -match '^\s*\{' } | Select-Object -Last 1) | ConvertFrom-Json) } catch { return $null } }
function Summary {
    Log ""; Log "================ SYNTHÈSE 2.2.6-b ================"
    foreach ($k in $script:results.Keys) { Log ("{0,-62} {1}" -f $k, $script:results[$k]) }
    $t = Get-NlTally $script:results
    Log ("Total : {0} contrôles 2.2.6-b — PASS {1}, FAIL {2}, BLOCKED {3} (+ non-régression 2.3.1, 2.2.6-a, 2.2.4, 2.2.3-e, 2.2.3-d, R3, D14, 2.2.3-c, 2.2.3-b, 2.2.3-a, 2.2.2-c, 2.2.2-b, 2.2.2-a, 2.2.1, 2.1, 2.0, 1.2)" -f $t.Total, $t.Pass, $t.Fail, $t.Blocked)
    Log ("Verdict : {0} ; durée {1:N0} min" -f $(if ($t.Ok) { "VALIDATION RÉUSSIE" } else { "VALIDATION NON RÉUSSIE (tout FAIL ou BLOCKED l'empêche)" }), ((Get-Date) - $script:runStart).TotalMinutes)
    Log "Journal : $script:log"
    return $t.Code
}
function Stop-Validation([string]$cause, [string]$hint, [string[]]$blockedNames) {
    foreach ($n in $blockedNames) { if (-not $script:results.Contains($n)) { Blocked $n $cause } }
    Log ""
    Log "ARRÊT PROPRE — cause : $cause. $hint"
    Log "Aucun contournement, aucun seuil modifié, aucun lancement forcé."
    exit (Summary)
}

$envVars = ReadEnv
foreach ($k in $envVars.Keys) { if ($k -match 'PASSWORD|SECRET|SIGNING|TOKEN|API_KEY|KEY' -and $envVars[$k]) { $script:secrets += $envVars[$k] } }
$PGU = if ($envVars['POSTGRES_USER']) { $envVars['POSTGRES_USER'] } else { "nurselearn" }
$PGDB = if ($envVars['POSTGRES_DB']) { $envVars['POSTGRES_DB'] } else { "nurselearn" }
$PGPW = $envVars['POSTGRES_PASSWORD']
$APIPW = $envVars['API_DB_PASSWORD']
$SCANPW = $envVars['MEDIA_SCANNER_DB_PASSWORD']
function Psql([string]$sql, [string]$db = $PGDB) { (docker compose exec -T postgres psql -U $PGU -d $db -X -q -At -c $sql 2>&1 | ForEach-Object { "$_" }) -join " " }
function LoginAs([string]$user, [string]$pw) { (((docker compose exec -T -e "PGPASSWORD=$pw" postgres psql -h 127.0.0.1 -U $user -d $PGDB -X -q -At -c "SELECT current_user" 2>&1) | Out-String).Trim() -eq $user) }
function Ops([string]$opt) { (docker compose run --rm --no-deps -T s3-init python -m app.ops.s3_provision $opt 2>&1 | ForEach-Object { "$_" }) -join "`n" }
$EVAL17 = @('questions', 'answers', 'question_references', 'quizzes', 'quiz_questions', 'exam_attempts', 'attempt_responses',
    'competencies', 'competency_scopes', 'learning_objectives', 'objective_competencies', 'competency_assessments',
    'quiz_versions', 'module_version_quizzes', 'question_safety_retractions', 'attempt_status_events', 'question_objectives')
function CountsOf([string[]]$tables) { Psql ("SELECT " + (($tables | ForEach-Object { "(SELECT count(*) FROM $_)" }) -join " || ' ' || ")) }
$COUNTS = "SELECT (SELECT count(*) FROM users) || ' ' || (SELECT count(*) FROM user_roles) || ' ' || (SELECT count(*) FROM organizations) || ' ' || (SELECT count(*) FROM programs) || ' ' || (SELECT count(*) FROM lesson_versions) || ' ' || (SELECT count(*) FROM program_releases) || ' ' || (SELECT count(*) FROM media_assets) || ' ' || (SELECT count(*) FROM enrollments) || ' ' || (SELECT count(*) FROM learning_events) || ' ' || (SELECT count(*) FROM audit_logs) || ' ' || (SELECT count(*) FROM medical_references) || ' ' || (SELECT count(*) FROM editorial_decisions)"
$TABLES = "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename <> 'alembic_version'"
$INVENTORY = "SELECT (SELECT count(*) FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace WHERE n.nspname = 'public' AND c.contype = 'f') || ' ' || (SELECT count(*) FROM pg_indexes WHERE schemaname = 'public') || ' ' || (SELECT count(*) FROM pg_trigger t JOIN pg_class r ON r.oid = t.tgrelid JOIN pg_namespace n ON n.oid = r.relnamespace WHERE n.nspname = 'public' AND NOT t.tgisinternal)"
# Données fictives encore publiées (programmes « e2e-<6 hex>- », tous passages) :
#   1re valeur : éditions fictives à l'état « published » ;
#   2e valeur  : versions de module fictives « published » qu'AUCUNE édition publiée ne cite plus ;
#   3e valeur  : versions de leçon fictives « published » qu'AUCUNE édition publiée ne cite plus.
# 0|0|0 = plus aucune donnée fictive exposée ni laissée publiée hors édition publiée.
$FICTIVE_PUBLISHED = "SELECT (SELECT count(*) FROM program_releases r JOIN programs p ON p.id = r.program_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND r.status = 'published') || '|' || (SELECT count(DISTINCT mv.id) FROM programs p JOIN program_releases r ON r.program_id = p.id JOIN program_release_modules m ON m.release_id = r.id JOIN module_versions mv ON mv.id = m.module_version_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND mv.status = 'published' AND NOT nl_module_version_in_published_release(mv.id)) || '|' || (SELECT count(DISTINCT lv.id) FROM programs p JOIN program_releases r ON r.program_id = p.id CROSS JOIN LATERAL nl_release_lessons(r.id) x JOIN lesson_versions lv ON lv.id = x.lesson_version_id WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND lv.status = 'published' AND NOT nl_lesson_version_in_published_release(lv.id))"
function Snap { @(docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -At -v ON_ERROR_STOP=1 -f /database/checks/app_roles_snapshot.sql 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^(role:|proprietaires_et_acl\|)' }) }
$status = ' (PASSED|FAILED|SKIPPED|ERROR|XFAIL|XPASS)(\s+\[|\s*$)'
function StatusOf([string]$l) { $m = [regex]::Match($l, $status); if ($m.Success) { $m.Groups[1].Value } else { '' } }

# Noms des contrôles dépendants, marqués BLOCKED (jamais réussis) si un prérequis manque.
$CHAIN = @("non_regression_2_3_1_et_anterieures", "sauvegarde_worker_arrete_non_redemarre", "chaine_npm_audit", "chaine_pip_audit",
    "chaine_sauvegarde_restauration_apres_0013", "chaine_restauration_privileges_nl_api_sans_exces", "chaine_garde_refuse_le_cluster_applicatif",
    "chaine_non_regression_2_2_6a_et_anterieures")
$SPECIFIC = @("pytest_2_2_6b", "pytest_2_2_6b_concurrence", "pytest_2_2_6b_adversariaux", "pytest_editorial_non_regression",
    "preuve_negative_garde_ev3", "preuve_negative_empreintes_strictement_egales", "preuve_negative_connexions_reelles",
    "vitest_2_2_6b_et_editorial", "playwright_13_parcours_2_2_6b_sans_echec_ni_saut", "captures_fr_en_bureau_mobile",
    "donnees_fictives_inventaire_et_cloture", "donnees_fictives_0_0_0", "donnees_fictives_cloture_idempotente")

Log "NurseLearn AI — validation 2.2.6-b (composition des versions de module, archivage, abandon) — $(Get-Date -Format o)"
docker compose up -d --wait postgres redis s3 2>&1 | Out-Null
$left = @(Remove-NlIsolatedLeftovers)
if ($left.Count) { Log "Conteneurs de test jetables d'un passage antérieur supprimés (étiquette et nom vérifiés) : $($left -join ', ')" }

# -----------------------------------------------------------------------------
# 1. Contrôles préalables bloquants (lecture seule) et périmètre Git
# -----------------------------------------------------------------------------
function Invoke-Preflight([string]$label) {
    $pStart = Get-Date
    powershell -ExecutionPolicy Bypass -File "$root\scripts\preflight-phase2.2.4.ps1" | Out-Null
    $code = $LASTEXITCODE
    $f = Get-ChildItem "$logDir\preflight-2.2.4-*.log" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $pStart } | Sort-Object LastWriteTime | Select-Object -Last 1
    $lines = if ($f) { @(Select-String -Encoding UTF8 -Path $f.FullName -Pattern "^\s*=> \[(PASS|FAIL)\]" | ForEach-Object { $_.Line.Trim() }) } else { @() }
    $info = if ($f) { @(Select-String -Encoding UTF8 -Path $f.FullName -Pattern "signatures sur disque|signatures chargées par clamd|moteur :" | ForEach-Object { $_.Line.Trim() }) } else { @() }
    $failed = @($lines | Where-Object { $_ -match '\[FAIL\]' } | ForEach-Object { ($_ -split '\s+')[2] })
    $age = -1.0
    $ageLine = $lines | Where-Object { $_ -match 'signatures_fraiches_pour_tout_le_passage .*âge=([0-9.,]+) h' } | Select-Object -Last 1
    if ($ageLine) { $age = [double](([regex]::Match($ageLine, 'âge=([0-9.,]+) h').Groups[1].Value) -replace ',', '.') }
    $disk = ""; $loaded = ""
    $sigLine = $lines | Where-Object { $_ -match 'signatures_chargees_egales_disque disque=(\d*) chargée=(\d*)' } | Select-Object -Last 1
    if ($sigLine) { $m = [regex]::Match($sigLine, 'disque=(\d*) chargée=(\d*)'); $disk = $m.Groups[1].Value; $loaded = $m.Groups[2].Value }
    Log "    ($label) journal $(if ($f) { $f.Name } else { 'absent' }) ; contrôles en échec : $(if ($failed.Count) { $failed -join ', ' } else { 'aucun' })"
    foreach ($l in $info) { Log "    $l" }
    return [pscustomobject]@{ Code = $code; Failed = $failed; Age = $age; Disk = $disk; Loaded = $loaded; Log = $f }
}

Log ""; Log ">>> 1. Contrôles préalables (scripts\preflight-phase2.2.4.ps1 + exigences 2.2.6-b), lecture seule"
$pf = Invoke-Preflight "initial"
Result "controle_prealable_2_2_4_conditions_reunies" ($pf.Code -eq 0) "code=$($pf.Code)"
Result "signatures_clamav_moins_de_42_h" ($pf.Age -ge 0 -and $pf.Age -lt $MAX_SIG_AGE_H) "âge=$($pf.Age) h (exigé < $MAX_SIG_AGE_H h, soit âge + $RUN_MARGIN_H h < $TEST_MAX_AGE_H h ; limite applicative de 48 h inchangée)"
Result "signatures_chargees_egales_disque" ($pf.Disk -and $pf.Disk -eq $pf.Loaded) "disque=$($pf.Disk) chargée=$($pf.Loaded)"
$availGB = Get-NlAvailableGB
Result "memoire_disponible_2_5_go" ($availGB -ge $MIN_AVAILABLE_GB) "disponible=$availGB Go (≥ $MIN_AVAILABLE_GB)"
$drive = (Get-Item $root).PSDrive
$freeGB = [math]::Round($drive.Free / 1GB, 1)
Result "espace_disque_suffisant" ($freeGB -ge $MIN_DISK_GB) "$($drive.Name): libre=$freeGB Go (≥ $MIN_DISK_GB)"
$others = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match 'validate-phase|validate-r3|validate-d14|backup-restore-media' })
Result "aucune_autre_validation_en_cours" ($others.Count -eq 0) "processus=$(@($others | ForEach-Object { $_.ProcessId }) -join ',')"
$preFailed = @($pf.Failed) + @(@("signatures_clamav_moins_de_42_h", "signatures_chargees_egales_disque", "memoire_disponible_2_5_go", "espace_disque_suffisant", "aucune_autre_validation_en_cours") | Where-Object { $results[$_] -ne "PASS" })
if ($preFailed.Count -gt 0) {
    $cause = Get-NlBlockCause $preFailed
    $hint = switch ($cause) {
        "mémoire insuffisante" { "Libérer de la mémoire en fermant VOUS-MÊME des applications, puis relancer." }
        "signatures ClamAV trop anciennes" { "Attendre une vraie mise à jour de freshclam, puis relancer." }
        "incohérence des signatures ClamAV (disque, clamd, worker)" { "Attendre le rechargement de clamd (notification freshclam), puis relancer." }
        "service indisponible" { "Démarrer la pile (docker compose --profile media up -d --wait), puis relancer." }
        default { "Voir les contrôles en échec ci-dessus." }
    }
    Stop-Validation $cause $hint (@("etat_git_et_perimetre", "inventaire_initial", "sauvegarde_avant_tests_verifiee_et_restauree") + $CHAIN + $SPECIFIC)
}

Log ""; Log ">>> État Git et périmètre"
$branch = git branch --show-current 2>$null
Log "    $branch @ $(git rev-parse --short HEAD 2>$null)"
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
    "docs\VALIDATION-PHASE2.2.6B.md", "apps\web\components\media\ReauthCard.tsx"
)
$missing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_)) })
Result "fichiers_2_2_6b_presents" ($missing.Count -eq 0) "absents=$($missing -join ',')"
$reauthMoved = @(git diff --name-status origin/main...HEAD -- apps/web/components/media/ReauthCard.tsx 2>$null)
Result "reauthcard_reutilise_non_deplace" ($reauthMoved.Count -eq 0) "$(if ($reauthMoved.Count) { $reauthMoved -join ' ' } else { 'inchangé' })"
$actions = Get-Content -Raw -Encoding UTF8 (Join-Path $root "apps\web\lib\editorial-actions.ts")
Result "aucune_action_delete_de_version" (-not ($actions -match 'method:\s*"DELETE"')) "lib/editorial-actions.ts"
$remote = (git ls-remote --heads origin $branch 2>&1 | Out-String).Trim()
Result "branche_non_poussee_au_depart" ([string]::IsNullOrWhiteSpace($remote)) $(if ($remote) { $remote } else { "absente de origin" })

# -----------------------------------------------------------------------------
# 2. Inventaire initial
# -----------------------------------------------------------------------------
Log ""; Log ">>> 2. Inventaire initial"
$volsBefore = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" } | Sort-Object)
Log "    volumes : $($volsBefore -join ', ')"
$countsBefore = Psql $COUNTS
Log "    base (users user_roles organizations programs lesson_versions program_releases media_assets enrollments learning_events audit_logs medical_references editorial_decisions) = $countsBefore"
$invBefore = Json (Ops "--inventory")
Log "    objets S3 : $(if ($invBefore) { $invBefore | ConvertTo-Json -Compress } else { 'illisible' })"
$snapA = Snap   # niveau A : empreintes gardées en mémoire, jamais affichées ni journalisées
Log "    empreintes des comptes (niveau A) : $($snapA.Count) éléments (en mémoire seulement)"
$rev0 = Psql "SELECT version_num FROM alembic_version"
Result "base_en_0013_une_tete" ($rev0 -eq "0013_assessment_versioning" -and (Psql "SELECT count(*) FROM alembic_version") -eq "1") $rev0
Log "    données fictives publiées au départ (éditions|versions de module|versions de leçon) = $(Psql $FICTIVE_PUBLISHED)"

# -----------------------------------------------------------------------------
# 3-5. Sauvegarde chiffrée, restauration isolée, nettoyage des ressources temporaires
# -----------------------------------------------------------------------------
Log ""; Log ">>> 3-5. Sauvegarde chiffrée vérifiée, restauration isolée, nettoyage des ressources de restauration"
$bStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\backup-restore-media.ps1" | Out-Null
$bCode = $LASTEXITCODE
$bj = Get-ChildItem "$logDir\backup-restore-*.json" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $bStart } | Sort-Object LastWriteTime | Select-Object -Last 1
$bk = $null; try { $bk = Get-Content $bj.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $bk = $null }
$bOk = ($bCode -eq 0 -and $bk -and $bk.ok -and $bk.restauration.ok -and $bk.archive_hors_git -and $bk.cle_absente_du_manifeste -and $bk.base_de_travail_inchangee -and "$($bk.restauration.verify_head_detail)" -match '84 tables')
Result "sauvegarde_avant_tests_verifiee_et_restauree" $bOk "code=$bCode archive=$(if ($bk) { $bk.backup.archive } else { '?' }) restauration=$(if ($bk) { $bk.restauration.ok } else { '?' }) verify_head=$(if ($bk) { $bk.restauration.verify_head_detail } else { '?' }) — $(if ($bj) { $bj.Name } else { 'résultat absent' })"
$restoreLeft = @(docker ps -a --filter "name=nl-restore-" --format '{{.Names}}' 2>$null) + @(docker network ls --filter "name=nl-restore-" --format '{{.Name}}' 2>$null)
Result "ressources_de_restauration_nettoyees" ($restoreLeft.Count -eq 0) "conteneurs et réseaux « nl-restore-* » restants : $(if ($restoreLeft.Count) { $restoreLeft -join ', ' } else { 'aucun' })"
if (-not $bOk) { Stop-Validation "autre erreur du dispositif de validation (sauvegarde non conforme)" "Aucun test n'est lancé." ($CHAIN + $SPECIFIC) }

# -----------------------------------------------------------------------------
# 6-8. Services, mémoire (attente mesurée), ClamAV revérifié
# -----------------------------------------------------------------------------
Log ""; Log ">>> 6. Services"
docker compose --profile media up -d --wait 2>&1 | Out-Null
# Même liste et même règle que scripts\preflight-phase2.2.4.ps1 (running, et healthy lorsqu'un contrôle de santé existe).
$st = (docker compose --profile media ps --format '{{.Service}}={{.State}}/{{.Health}}' 2>&1 | Out-String).Trim() -replace "`r?`n", " "
$bad = @(@('postgres', 'redis', 's3', 'mailpit', 'api', 'web', 'media-delivery', 'media-worker', 'clamd', 'freshclam') | Where-Object { $st -notmatch "(^|\s)$_=running/(healthy)?(\s|$)" })
Result "services_10_sur_10" ($bad.Count -eq 0) $(if ($bad.Count) { "non sains : $($bad -join ', ')" } else { "10/10" })
if ($bad.Count -gt 0) { Stop-Validation "service indisponible" "Démarrer la pile, puis relancer." ($CHAIN + $SPECIFIC) }

function Wait-Memory([string]$label, [string]$checkName) {
    Log ""; Log ">>> Mémoire avant $label (mesure toutes les $MEMORY_STEP_S s, au plus $MEMORY_WAIT_S s, seuil $MIN_AVAILABLE_GB Go)"
    $w = Wait-NlMemory -MinGB $MIN_AVAILABLE_GB -Max $MEMORY_WAIT_S -Step $MEMORY_STEP_S -Measure { Get-NlAvailableGB } -Sleep { param($s) Start-Sleep -Seconds $s } -Clock { Get-Date }
    foreach ($s in $w.Samples) { Log "    $s" }
    Result $checkName $w.Ok "dernière mesure $($w.Last) Go après $($w.Elapsed) s (seuil $MIN_AVAILABLE_GB Go ; aucune ressource réduite, aucun processus arrêté)"
    return $w.Ok
}
Log ""; Log ">>> 7. Mémoire"
$memOk = Wait-Memory "la chaîne de non-régression" "memoire_avant_chaine"
if (-not $memOk) { Stop-Validation "mémoire insuffisante" "La chaîne n'est pas lancée. Fermer VOUS-MÊME des applications, puis relancer." ($CHAIN + $SPECIFIC) }

Log ""; Log ">>> 8. ClamAV revérifié après l'attente (avant les suites ClamAV réelles)"
$pf2 = Invoke-Preflight "avant la chaîne"
$sc = Json ((docker compose exec -T media-worker python -m app.workers.media_scan --self-check 2>&1 | ForEach-Object { "$_" }) -join "`n")
$workerVer = if ($sc) { "$($sc.signature_version)" } else { "" }
Log "    worker : signatures $workerVer, publiées le $(if ($sc) { $sc.signatures_published_at }), âge $(if ($sc) { $sc.signature_age_hours }) h"
Result "signatures_coherentes_disque_clamd_worker" ($pf2.Disk -and $pf2.Disk -eq $pf2.Loaded -and $pf2.Disk -eq $workerVer) "disque=$($pf2.Disk) clamd=$($pf2.Loaded) worker=$workerVer"
Result "signatures_fraiches_avant_chaine" ($pf2.Age -ge 0 -and ($pf2.Age + $RUN_MARGIN_H) -lt $TEST_MAX_AGE_H) "âge=$($pf2.Age) h ; exigé : âge + $RUN_MARGIN_H h < $TEST_MAX_AGE_H h ; marge restante $([math]::Round($TEST_MAX_AGE_H - $pf2.Age, 1)) h pour la chaîne (ses propres contrôles de fraîcheur restent appliqués)"
Result "controle_prealable_avant_chaine" ($pf2.Code -eq 0) "code=$($pf2.Code)"
$pre2 = @($pf2.Failed) + @(@("signatures_coherentes_disque_clamd_worker", "signatures_fraiches_avant_chaine") | Where-Object { $results[$_] -ne "PASS" })
if ($pre2.Count -gt 0) { Stop-Validation (Get-NlBlockCause $pre2) "La chaîne n'est pas lancée." ($CHAIN + $SPECIFIC) }

# -----------------------------------------------------------------------------
# 9. Chaîne complète de non-régression (2.3.1 → 2.2.6-a → 2.2.4 → … → 1.2) et audits
# -----------------------------------------------------------------------------
Log ""; Log ">>> 9. Non-régression : scripts\validate-phase2.3.1.ps1 (et toute la chaîne antérieure)"
$regStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\validate-phase2.3.1.ps1" | Out-Null
$reg = Get-ChildItem "$logDir\phase2.3.1-*.log" -ErrorAction SilentlyContinue | Where-Object { $_.CreationTime -ge $regStart } | Sort-Object LastWriteTime | Select-Object -Last 1
$chainBlocked = $false
if ($reg) { $chainBlocked = [bool](Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "=> \[FAIL\] controle_prealable_conditions_reunies" | Select-Object -First 1) }
if (-not $reg) {
    foreach ($n in $CHAIN) { Blocked $n "aucun journal 2.3.1 produit" }
} elseif ($chainBlocked) {
    foreach ($n in $CHAIN) { Blocked $n "contrôle préalable de la chaîne refusé ($($reg.Name))" }
} else {
    $summary = Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "^Total : (\d+) contrôles 2\.3\.1.*, (\d+) échec" | Select-Object -Last 1
    $fails = if ($summary) { [int]$summary.Matches[0].Groups[2].Value } else { -1 }
    Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "=> \[FAIL\]" | ForEach-Object { Log "    $($_.Line.Trim())" }
    Result "non_regression_2_3_1_et_anterieures" ($fails -eq 0) "$($summary.Line) — journal $($reg.Name)"
    $bk2 = Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "=> \[(PASS|FAIL)\] sauvegarde_worker_arrete_non_redemarre" | Select-Object -Last 1
    if ($bk2) { Result "sauvegarde_worker_arrete_non_redemarre" ($bk2.Matches[0].Groups[1].Value -eq "PASS") $bk2.Line.Trim() } else { Blocked "sauvegarde_worker_arrete_non_redemarre" "ligne absente du journal de ce passage" }
    foreach ($k in @("npm_audit", "pip_audit", "sauvegarde_restauration_apres_0013", "restauration_privileges_nl_api_sans_exces", "garde_refuse_le_cluster_applicatif", "non_regression_2_2_6a_et_anterieures")) {
        $hit = Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "=> \[(PASS|FAIL)\] $k" | Select-Object -Last 1
        if ($hit) { Result "chaine_$k" ($hit.Matches[0].Groups[1].Value -eq "PASS") $hit.Line.Trim() } else { Blocked "chaine_$k" "ligne absente du journal de ce passage" }
    }
    $subs = @(Get-ChildItem "$logDir\*.log" -ErrorAction SilentlyContinue | Where-Object { $_.CreationTime -ge $regStart -and $_.Name -match '^phase' } | Sort-Object CreationTime | ForEach-Object { $_.Name })
    Log "    journaux de la chaîne produits par ce passage : $($subs -join ', ')"
}

# -----------------------------------------------------------------------------
# 10-11. Tests propres à 2.2.6-b, puis clôture des données fictives
# -----------------------------------------------------------------------------
$memOk2 = Wait-Memory "les tests propres à 2.2.6-b (Chrome et Node)" "memoire_avant_tests_2_2_6b"
if (-not $memOk2) {
    foreach ($n in $SPECIFIC) { Blocked $n "mémoire insuffisante après la chaîne" }
} else {
    Log ""; Log ">>> 10a. Tests API 2.2.6-b et éditoriaux (PostgreSQL de test jetable, Redis de la pile, aucune écriture applicative)"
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
    foreach ($l in ($pyOut -split "`n" | Where-Object { $_ -match '^=+ .*(passed|failed|error).* =+$' })) { Log "    $(Mask $l.Trim())" }
    foreach ($l in ($lines | Where-Object { (StatusOf $_) -cne 'PASSED' })) { Log "    $l" }
    function FileTests([string]$file) { @($lines | Where-Object { $_ -match [regex]::Escape($file) }) }
    function AllPassed([object[]]$set, [int]$min) { $set.Count -ge $min -and @($set | Where-Object { (StatusOf $_) -cne 'PASSED' }).Count -eq 0 }
    $own = FileTests 'test_editorial_266b.py'
    Result "pytest_2_2_6b" (AllPassed $own 19) "$($own.Count) tests (B1, B2, S-01 à S-13 ; aucun saut admis)"
    $conc = @($own | Where-Object { $_ -match 'test_s1[13]_|test_s04_' })
    Result "pytest_2_2_6b_concurrence" (AllPassed $conc 5) "$($conc.Count) tests"
    $adv = @($own | Where-Object { $_ -match 'test_s0[1569]_|test_s1[02]_|versions_must_match|copy_from_another' })
    Result "pytest_2_2_6b_adversariaux" (AllPassed $adv 7) "$($adv.Count) tests"
    Result "pytest_editorial_non_regression" ((AllPassed (FileTests 'test_editorial_ui_266a.py') 13) -and (AllPassed (FileTests 'test_editorial.py') 30) -and (AllPassed (FileTests 'test_learning.py') 11)) "2.2.6-a $((FileTests 'test_editorial_ui_266a.py').Count), éditorial $((FileTests 'test_editorial.py').Count), parcours $((FileTests 'test_learning.py').Count)"

    # Preuve négative ISOLÉE (niveau B) : empreinte juste avant, preuve, empreinte juste après ; rien d'autre entre les
    # deux relevés (aucun redémarrage, aucun réensemencement). La garde doit refuser AVANT toute instruction.
    Log ""; Log ">>> 10b. Preuve négative EV-3 (niveau B)"
    $fakeToken = New-NlRandomHex 32
    $guardCmd = "pip install -q --disable-pip-version-check --root-user-action=ignore -e '.[dev]' >/dev/null 2>&1 && python -m pytest -q -p no:cacheprovider tests/api/test_editorial_266b.py ; echo NL_GUARD=`$?"
    $snapB1 = Snap
    $refusal = (docker run --rm -v "${root}:/repo" -w /repo/services/api --network nurselearn_default `
        -e "NL_TEST_ADMIN_DATABASE_URL=postgresql://${PGU}:${PGPW}@postgres:5432/${PGDB}" -e "DATABASE_URL=postgresql+asyncpg://nl_api:${APIPW}@postgres:5432/${PGDB}" `
        -e "NL_TEST_CLUSTER_TOKEN=$fakeToken" -e PYTHONDONTWRITEBYTECODE=1 python:3.12-slim sh -c $guardCmd 2>&1 | Out-String)
    $snapB2 = Snap
    $guardLine = ($refusal -split "`n" | Where-Object { $_ -match 'REFUS \(EV-3\)' } | Select-Object -First 1)
    Result "preuve_negative_garde_ev3" ($refusal -match 'NL_GUARD=(2|3|4)\b' -and $guardLine -and -not ($refusal -match '\d+ passed')) "$(Mask "$guardLine".Trim())"
    Result "preuve_negative_empreintes_strictement_egales" (Test-NlSnapStrict $snapB1 $snapB2) "$($snapB1.Count) éléments relevés juste avant et juste après (égalité stricte, aucune tolérance)"
    $apiLogin = LoginAs "nl_api" $APIPW; $scanLogin = LoginAs "nl_media_scanner" $SCANPW
    Result "preuve_negative_connexions_reelles" ($apiLogin -and $scanLogin) "nl_api=$apiLogin nl_media_scanner=$scanLogin"

    Log ""; Log ">>> 10c. Vitest (2.2.6-b et éditorial)"
    $vScript = 'npm ci --no-audit --no-fund --silent >/dev/null 2>&1; echo NL_CI=$?; npx vitest run tests/module-versions.test.tsx tests/editorial.test.tsx >/tmp/v 2>&1; echo NL_VITEST=$?; grep -E ''Tests '' /tmp/v | sed ''s/^/NL_VT /'''
    $v = (docker run --rm -v "${root}:/repo" -v /repo/apps/web/node_modules -w /repo/apps/web -e NO_COLOR=1 -e CI=1 node:22-bookworm sh -c $vScript 2>&1 | Out-String) -replace "\x1b\[[0-9;]*m", ''
    $vt = [regex]::Match($v, "NL_VT\s+Tests\s+(\d+) passed"); $vtFail = [regex]::Match($v, "NL_VT\s+Tests\s+.*?(\d+) failed")
    Result "vitest_2_2_6b_et_editorial" ([regex]::Match($v, "NL_VITEST=(\d+)").Groups[1].Value -eq "0" -and $vt.Success -and [int]$vt.Groups[1].Value -ge 36 -and -not $vtFail.Success) "réussis=$($vt.Groups[1].Value)"
    git checkout -- apps/web/next-env.d.ts 2>$null | Out-Null

    Log ""; Log ">>> 10d. 13 parcours Playwright + axe 2.2.6-b (pile réelle, Google Chrome, FR/EN, bureau et mobile)"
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
    # La préparation consomme une part de la limite de débit existante (300 requêtes/min) : simple attente.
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

    # 11. Clôture : inventaire en LECTURE SEULE, puis workflow (éditions → versions de module → versions de leçon) ;
    #     objets du passage ET résidus de passages 2.2.6-b antérieurs reconnus à leurs marqueurs. Aucune suppression.
    Log ""; Log ">>> 11. Clôture des données fictives (inventaire en lecture seule, puis workflow)"
    $aj = Json (SetupPy "python scripts/e2e_266b_setup.py --archive /fixtures/266b.json")
    if ($aj) {
        $res = ($aj.resultats.PSObject.Properties | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' '
        Log "    inventaire : $(@($aj.inventaire).Count) objets ; résultats : $res"
        foreach ($o in @($aj.inventaire | Where-Object { $_.etat -eq 'published' })) { Log "    objet publié inventorié : $($o.type) $($o.id) auteur=$($o.auteur) portée=$($o.portee) références=$(@($o.references).Count) provenance=$($o.provenance)" }
        foreach ($o in @($aj.hors_perimetre)) { Log "    HORS PÉRIMÈTRE (non traité) : $($o.type) $($o.id) — $($o.provenance)" }
        foreach ($o in @($aj.refus)) { Log "    REFUS (non contourné) : $($o.type) $($o.id) — $($o.detail)" }
        foreach ($o in @($aj.protege)) { Log "    PROTÉGÉ (non archivé) : $($o.type) $($o.id) — $($o.detail)" }
    }
    Result "donnees_fictives_inventaire_et_cloture" ($aj -and @($aj.refus).Count -eq 0 -and @($aj.hors_perimetre).Count -eq 0 -and @($aj.modules_sans_marqueurs).Count -eq 0) "$(if ($aj) { "clôturés=$($aj.closed) refus=$(@($aj.refus).Count) hors périmètre=$(@($aj.hors_perimetre).Count) protégés=$(@($aj.protege).Count)" } else { 'rapport illisible' })"
    $fictPub = Psql $FICTIVE_PUBLISHED
    Result "donnees_fictives_0_0_0" ($fictPub -eq "0|0|0") "éditions publiées | versions de module publiées hors édition publiée | versions de leçon publiées hors édition publiée = $fictPub"
    $again = Json (SetupPy "python scripts/e2e_266b_setup.py --archive /fixtures/266b.json")
    Result "donnees_fictives_cloture_idempotente" ($again -and [int]$again.closed -eq 0 -and @($again.refus).Count -eq 0) "seconde exécution : clôturés=$(if ($again) { $again.closed } else { '?' })"
    Remove-Item -LiteralPath $fx -Recurse -Force -ErrorAction SilentlyContinue
    Result "fichiers_temporaires_retires" (-not (Test-Path -LiteralPath $fx)) "(fichier de préparation : mots de passe et jeton fictifs supprimés)"
}

# -----------------------------------------------------------------------------
# 12. Intégrité finale
# -----------------------------------------------------------------------------
Log ""; Log ">>> 12. Intégrité finale"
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
# Niveau A : inventaire initial ↔ état final ; vérificateurs re-salés documentés à part (connexion vérifiée).
$snapEnd = Snap
$loginOk = @{ "role:nl_api:verificateur" = (LoginAs "nl_api" $APIPW); "role:nl_media_scanner:verificateur" = (LoginAs "nl_media_scanner" $SCANPW) }
$cmp = Compare-NlSnap $snapA $snapEnd $loginOk
Result "comptes_et_privileges_conformes_niveau_a" ($cmp.CountOk -and $cmp.Unexpected.Count -eq 0) "$($snapA.Count) éléments ; écarts inattendus : $(if ($cmp.Unexpected.Count) { $cmp.Unexpected -join ', ' } else { 'aucun' })"
Log "    vérificateurs de mot de passe re-salés par le redémarrage de la pile (mot de passe inchangé, connexion vérifiée) : $(if ($cmp.Resalted.Count) { $cmp.Resalted -join ', ' } else { 'aucun' })"
$scanEnd = Json ((docker compose exec -T media-worker python -m app.workers.media_scan --self-check 2>&1 | ForEach-Object { "$_" }) -join "`n")
Result "worker_antivirus_fonctionnel" ($scanEnd -and "$($scanEnd.signature_version)" -match '^\d+$' -and $scanEnd.identity[0] -eq 'nl_media_scanner') "identité=$(if ($scanEnd) { $scanEnd.identity[0] }) signatures=$(if ($scanEnd) { $scanEnd.signature_version }) âge=$(if ($scanEnd) { $scanEnd.signature_age_hours }) h"
Result "signatures_fraiches_fin_de_passage" ([bool]($scanEnd -and $scanEnd.signatures_fresh -and [double]$scanEnd.signature_age_hours -lt $TEST_MAX_AGE_H)) "âge=$(if ($scanEnd) { $scanEnd.signature_age_hours }) h (< $TEST_MAX_AGE_H h ; limite applicative 48 h inchangée)"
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

exit (Summary)
