# =============================================================================
# NurseLearn AI — Validation de la Phase 2.3.1 (modèle d'évaluation versionné, migration 0013)
# Usage (PowerShell, racine du dépôt C:\NurseLearnAI-git, branche phase-2.3.1-assessment-model, pile démarrée) :
#   powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.3.1.ps1
#
# 0. PORTE BLOQUANTE (si la base est encore en 0012) : scripts\gate-phase2.3.1.ps1 (lecture seule : Git, disque,
#    WSL, contrôle préalable 2.2.4 avec ClamAV, douze tables vides, 0012, une tête, 79 tables, privilèges).
#    Si la base est déjà en 0013 (relance), seul le contrôle préalable 2.2.4 est exigé. Échec : ARRÊT (code 4).
# 1. état Git : branche exacte, copie propre, migrations historiques 0001–0012 inchangées, SEULS les trois
#    fichiers 0013 ajoutés, fichiers de la phase présents ;
# 2. FENÊTRE DE MAINTENANCE (uniquement si la base est en 0012) — aucune écriture concurrente possible :
#    a. arrêt GRACIEUX des services écrivains (web, api, media-delivery, media-worker ; PostgreSQL, Redis,
#       RustFS et ClamAV restent démarrés) ; attente qu'aucune session applicative ne reste ouverte ;
#    b. re-confirmation immédiate : douze tables vides, 0012, 79 tables, une tête ; empreinte des compteurs ;
#    c. SAUVEGARDE chiffrée vérifiée et restauration isolée (scripts\backup-restore-media.ps1), clé jamais
#       affichée, archive hors Git. Elle n'est PAS atomique (E3-3 reste ouvert) : c'est l'arrêt des écrivains
#       qui garantit qu'aucune écriture n'a lieu entre la vérification finale et la migration ;
#    d. re-confirmation après sauvegarde (compteurs identiques, douze tables toujours vides) ;
#    e. application de 0013 par le conteneur `migrate` reconstruit (connexion d'administration, D14) ;
#    f. en cas d'échec : ARRÊT (code 5), AUCUN downgrade sur la base de travail, services remis dans leur état
#       initial, base et sauvegarde conservées pour diagnostic ;
#    g. redémarrage de la pile (images reconstruites) et attente de la santé ;
# 3. contrôles SQL réels après 0013 (database\checks\post_2_3_1.sql, READ ONLY) et verify_head (84 tables) ;
#    sondes ADVERSARIALES en connexion nl_api réelle sur la base de travail (aucune écriture possible : chaque
#    tentative porte sur zéro ligne et est refusée par les privilèges) ;
# 4. tests SQL 2.3.1 (0013, corrections du 2026-12-06 : garde verrouillée, rôle préexistant strict ; SECURITY
#    DEFINER ; contrat numérique ; garde EV-3) sur un PostgreSQL de TEST JETABLE (scripts\nl-isolated-postgres.ps1),
#    jamais sur celui de la pile ; équivalence du schéma Windows avec une installation neuve de 0013 corrigée ;
#    refus démontré d'une suite privilégiée visant le cluster applicatif ; empreintes des comptes avant/après ;
# 5. non-régression COMPLÈTE : scripts\validate-phase2.2.6a.ps1 (qui enchaîne 2.2.4 → 2.2.3-e … → 1.2 :
#    29 parcours éditoriaux, 22 apprenant, 24 médias, axe, pytest complets, Ruff, mypy, ESLint, Prettier,
#    TypeScript, build, ClamAV réel et EICAR, R3, D14, sauvegarde/restauration dont
#    `sauvegarde_worker_arrete_non_redemarre`) ; audits npm et pip (une seule validation lourde à la fois) ;
# 6. sauvegarde et restauration isolée APRÈS 0013 (verify_head exécuté dans la base restaurée : privilèges de
#    nl_api restaurés sans excès, 84 tables) ;
# 7. intégrité : volumes, compteurs, objets S3, 17 tables d'évaluation vides, aucune publication médicale,
#    pilote PAB en brouillon, aucun secret dans Git.
# Ne supprime aucun volume ni aucune donnée ; ne modifie ni Windows, ni WSL, ni la configuration Docker.
# Journal : docs\validation-logs\phase2.3.1-<date>.log (hors Git).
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
$log = Join-Path $logDir "phase2.3.1-$stamp.log"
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
function Summary {
    Log ""; Log "================ SYNTHÈSE 2.3.1 ================"
    $f = 0
    foreach ($k in $script:results.Keys) { $tag = if ($script:results[$k]) { "PASS" } else { "FAIL"; $f++ }; Log ("{0,-60} {1}" -f $k, $tag) }
    Log ("Total : {0} contrôles 2.3.1 (+ non-régression 2.2.6-a, 2.2.4, 2.2.3-e e3, 2.2.3-d, R3, D14, 2.2.3-c, 2.2.3-b, 2.2.3-a, 2.2.2-c, 2.2.2-b, 2.2.2-a, 2.2.1, 2.1, 1.2), {1} échec(s)" -f $script:results.Count, $f)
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
# Connexion applicative RÉELLE nl_api (mot de passe transmis par variable d'environnement, jamais en argument).
function ApiPsql([string]$sql) { (docker compose exec -T -e "PGPASSWORD=$APIPW" postgres psql -h 127.0.0.1 -U nl_api -d $PGDB -X -q -At -c $sql 2>&1 | ForEach-Object { "$_" }) -join " " }
function Ops([string]$opt) { (docker compose run --rm --no-deps -T s3-init python -m app.ops.s3_provision $opt 2>&1 | ForEach-Object { "$_" }) -join "`n" }
$DOUZE = @('questions', 'answers', 'question_references', 'quizzes', 'quiz_questions', 'exam_attempts', 'attempt_responses',
    'competencies', 'competency_scopes', 'learning_objectives', 'objective_competencies', 'competency_assessments')
$CINQ = @('quiz_versions', 'module_version_quizzes', 'question_safety_retractions', 'attempt_status_events', 'question_objectives')
function CountsOf([string[]]$tables) { Psql ("SELECT " + (($tables | ForEach-Object { "(SELECT count(*) FROM $_)" }) -join " || ' ' || ")) }
$COUNTS = "SELECT (SELECT count(*) FROM users) || ' ' || (SELECT count(*) FROM user_roles) || ' ' || (SELECT count(*) FROM organizations) || ' ' || (SELECT count(*) FROM programs) || ' ' || (SELECT count(*) FROM lesson_versions) || ' ' || (SELECT count(*) FROM program_releases) || ' ' || (SELECT count(*) FROM media_assets) || ' ' || (SELECT count(*) FROM enrollments) || ' ' || (SELECT count(*) FROM learning_events) || ' ' || (SELECT count(*) FROM audit_logs) || ' ' || (SELECT count(*) FROM medical_references) || ' ' || (SELECT count(*) FROM editorial_decisions)"
$TABLES = "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename <> 'alembic_version'"
$WRITERS = @("web", "api", "media-delivery", "media-worker")
function SvcState([string]$svc) { (docker compose --profile media ps -a --format '{{.State}}' $svc 2>$null | Out-String).Trim() }

Log "NurseLearn AI — validation 2.3.1 (modèle d'évaluation versionné, migration 0013) — $(Get-Date -Format o)"
docker compose up -d --wait postgres redis s3 2>&1 | Out-Null
$rev0 = Psql "SELECT version_num FROM alembic_version"
$left = @(Remove-NlIsolatedLeftovers)
if ($left.Count) { Log "Conteneurs de test jetables d'un passage antérieur supprimés (étiquette et nom vérifiés) : $($left -join ', ')" }
Log "Révision de la base de travail au départ : $rev0"

# -----------------------------------------------------------------------------
# 0. Porte bloquante (lecture seule)
# -----------------------------------------------------------------------------
if ($rev0 -eq "0012_enrollment_learning_journey") {
    Log ""; Log ">>> Porte opérationnelle (scripts\gate-phase2.3.1.ps1, lecture seule)"
    $gStart = Get-Date
    powershell -ExecutionPolicy Bypass -File "$root\scripts\gate-phase2.3.1.ps1" | Out-Null
    $gCode = $LASTEXITCODE
    $g = Get-ChildItem "$logDir\gate-2.3.1-*.log" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $gStart } | Sort-Object LastWriteTime | Select-Object -Last 1
    if ($g) { Select-String -Encoding UTF8 -Path $g.FullName -Pattern "=> \[FAIL\]|^Total :" | ForEach-Object { Log "    $($_.Line.Trim())" } }
    Result "porte_2_3_1_conditions_reunies" ($gCode -eq 0) "code=$gCode — journal $(if ($g) { $g.Name } else { 'absent' })"
    if ($gCode -ne 0) { Log ""; Log "ARRÊT PROPRE : porte non franchie ; rien n'a été modifié (ni arrêt de service, ni sauvegarde, ni migration)."; [void](Summary); exit 4 }
} elseif ($rev0 -eq "0013_assessment_versioning") {
    Log ""; Log ">>> Relance : 0013 déjà appliquée ; contrôle préalable (scripts\preflight-phase2.2.4.ps1, lecture seule)"
    $pStart = Get-Date
    powershell -ExecutionPolicy Bypass -File "$root\scripts\preflight-phase2.2.4.ps1" | Out-Null
    $pCode = $LASTEXITCODE
    $p = Get-ChildItem "$logDir\preflight-2.2.4-*.log" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $pStart } | Sort-Object LastWriteTime | Select-Object -Last 1
    Result "controle_prealable_conditions_reunies" ($pCode -eq 0) "code=$pCode — journal $(if ($p) { $p.Name } else { 'absent' })"
    if ($pCode -ne 0) { Log ""; Log "ARRÊT PROPRE : contrôle préalable bloquant ; rien n'a été modifié."; [void](Summary); exit 4 }
} else {
    Result "revision_de_depart_attendue" $false "révision $rev0 (attendu 0012 ou 0013) : ARRÊT, rien n'a été modifié"
    [void](Summary); exit 4
}

# -----------------------------------------------------------------------------
# 1. État Git
# -----------------------------------------------------------------------------
Log ""; Log ">>> État Git"
$branch = git branch --show-current 2>$null
Log "    $branch @ $(git rev-parse --short HEAD 2>$null)"
# 2.2.6-b : chaîne relancée depuis une branche ultérieure issue de main (0013 déjà intégrée par la PR #28).
$after231 = $branch -match '^phase-2\.2\.6b-'
Result "branche_2_3_1" ($branch -eq "phase-2.3.1-assessment-model" -or $after231) $branch
$dirty = (git status --porcelain --untracked-files=no 2>$null | Where-Object { $_ -notmatch 'docs/validation-logs' }) -join " "
Result "git_sans_modification_locale" ([string]::IsNullOrWhiteSpace($dirty)) $dirty
$hist = (git diff --diff-filter=MD --name-only origin/main...HEAD -- database/schema services/api/alembic/versions 2>$null) -join " "
Result "migrations_historiques_0001_0012_inchangees" ([string]::IsNullOrWhiteSpace($hist)) $hist
$added = @(git diff --diff-filter=A --name-only origin/main...HEAD -- database/schema services/api/alembic/versions 2>$null | Sort-Object) -join " "
$only0013 = "database/schema/0013_assessment_versioning.sql database/schema/0013_assessment_versioning_down.sql services/api/alembic/versions/0013_assessment_versioning.py"
$in_main = @($only0013 -split ' ' | Where-Object { git cat-file -e "origin/main:$_" 2>$null; $LASTEXITCODE -eq 0 }).Count -eq 3
Result "seule_migration_ajoutee_0013" ($added -eq $only0013 -or ($after231 -and [string]::IsNullOrWhiteSpace($added) -and $in_main)) $(if ($after231) { "branche ultérieure : aucune migration ajoutée ; 0013 présente dans origin/main=$in_main" } else { $added })
$files = @(
    "database\schema\0013_assessment_versioning.sql", "database\schema\0013_assessment_versioning_down.sql",
    "services\api\alembic\versions\0013_assessment_versioning.py", "database\tests\test_assessment_0013.py",
    "database\checks\gate_2_3_1.sql", "database\checks\post_2_3_1.sql", "scripts\gate-phase2.3.1.ps1",
    "database\checks\role_assessment_owner.sql", "database\checks\app_roles_snapshot.sql", "scripts\nl-isolated-postgres.ps1",
    "testing\nl_test_isolation.py", "testing\isolated_test_marker.sql", "database\tests\test_assessment_0013_hardening.py",
    "database\tests\test_isolation_guard.py", "docs\AUDIT-PHASE2.3.1-SECURITE.md",
    "docs\PHASE2.3.1-READINESS.md", "docs\PHASE2.3.1-TRACEABILITY.md", "docs\VALIDATION-PHASE2.3.1.md"
)
$missing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_)) })
Result "fichiers_2_3_1_presents" ($missing.Count -eq 0) "absents=$($missing -join ',')"
$forbidden = (git diff --name-only origin/main...HEAD 2>$null | Where-Object { $_ -match '^(services/api/app/domains/.*/(quiz|attempt|grading)|apps/web/app/.*/(quiz|evaluation))' }) -join " "
Result "aucun_endpoint_ni_ecran_de_quiz" ([string]::IsNullOrWhiteSpace($forbidden)) $forbidden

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

# -----------------------------------------------------------------------------
# 3. Fenêtre de maintenance et application de 0013 (seulement si la base est en 0012)
# -----------------------------------------------------------------------------
if ($rev0 -eq "0012_enrollment_learning_journey") {
    Log ""; Log ">>> Fenêtre de maintenance : arrêt des écrivains, re-confirmation, sauvegarde, application de 0013"
    $initial = @{}
    foreach ($s in $WRITERS) { $initial[$s] = SvcState $s }
    Log "    état initial des écrivains : $(($WRITERS | ForEach-Object { "$_=$($initial[$_])" }) -join ' ')"
    $running = @($WRITERS | Where-Object { $initial[$_] -eq 'running' })
    if ($running.Count) { docker compose --profile media stop -t 300 @running 2>&1 | Out-Null }
    $sessions = "?"
    for ($i = 0; $i -lt 60; $i++) {
        $sessions = Psql "SELECT count(*) FROM pg_stat_activity WHERE usename IN ('nl_api', 'nl_media_scanner')"
        if ($sessions -eq "0") { break }; Start-Sleep -Seconds 5
    }
    $stillUp = @($WRITERS | Where-Object { (SvcState $_) -eq 'running' })
    Result "ecrivains_arretes_sans_session_applicative" ($stillUp.Count -eq 0 -and $sessions -eq "0") "encore démarrés=$($stillUp -join ',') ; sessions nl_api/nl_media_scanner=$sessions"
    function RestoreWriters { $back = @($WRITERS | Where-Object { $initial[$_] -eq 'running' }); if ($back.Count) { docker compose --profile media start @back 2>&1 | Out-Null } }
    if (-not $script:results["ecrivains_arretes_sans_session_applicative"]) { RestoreWriters; Log "ARRÊT : écritures concurrentes possibles ; services remis dans leur état initial, rien n'a été migré."; [void](Summary); exit 5 }

    $douze1 = CountsOf $DOUZE
    $fp1 = Psql $COUNTS
    $rev1 = Psql "SELECT version_num FROM alembic_version"
    $heads1 = Psql "SELECT count(*) FROM alembic_version"
    $t1 = Psql $TABLES
    $zeros = (@($DOUZE | ForEach-Object { "0" }) -join " ")
    Result "reconfirmation_avant_sauvegarde" ($douze1 -eq $zeros -and $rev1 -eq "0012_enrollment_learning_journey" -and $heads1 -eq "1" -and $t1 -eq "79") "douze=[$douze1] révision=$rev1 têtes=$heads1 tables=$t1"
    if (-not $script:results["reconfirmation_avant_sauvegarde"]) { RestoreWriters; Log "ARRÊT : conditions non réunies ; aucune suppression, aucune migration ; stratégie de conservation à présenter."; [void](Summary); exit 5 }

    Log "    sauvegarde chiffrée vérifiée et restauration isolée (scripts\backup-restore-media.ps1)…"
    # La base sauvegardée est en 0012 : sa restauration est vérifiée avec le verify_head.sql de main (79 tables).
    $chk = Join-Path $root "backups\.checks-0012-$stamp"
    New-Item -ItemType Directory -Force $chk | Out-Null
    $vh0012 = (git show main:database/checks/verify_head.sql 2>$null | Out-String)
    [System.IO.File]::WriteAllText((Join-Path $chk "verify_head.sql"), $vh0012, (New-Object System.Text.UTF8Encoding $false))
    $bStart = Get-Date
    powershell -ExecutionPolicy Bypass -File "$root\scripts\backup-restore-media.ps1" -ChecksDir $chk | Out-Null
    $bCode = $LASTEXITCODE
    Remove-Item -LiteralPath $chk -Recurse -Force -ErrorAction SilentlyContinue
    $bj = Get-ChildItem "$logDir\backup-restore-*.json" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $bStart } | Sort-Object LastWriteTime | Select-Object -Last 1
    $bk = $null; try { $bk = Get-Content $bj.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $bk = $null }
    $bOk = ($bCode -eq 0 -and $bk -and $bk.ok -and $bk.restauration.ok -and $bk.archive_hors_git -and $bk.cle_absente_du_manifeste -and $bk.base_de_travail_inchangee -and "$($bk.restauration.verify_head_detail)" -match '79 tables')
    Result "sauvegarde_avant_0013_verifiee_et_restauree" $bOk "code=$bCode archive=$(if ($bk) { $bk.backup.archive } else { '?' }) restauration=$(if ($bk) { $bk.restauration.ok } else { '?' }) hors_git=$(if ($bk) { $bk.archive_hors_git } else { '?' }) — $(if ($bj) { $bj.Name } else { 'résultat absent' })"
    if (-not $bOk) { RestoreWriters; Log "ARRÊT : sauvegarde non conforme ; 0013 n'est PAS appliquée."; [void](Summary); exit 5 }

    $douze2 = CountsOf $DOUZE
    $fp2 = Psql $COUNTS
    $act = Psql "SELECT count(*) FROM pg_stat_activity WHERE usename IN ('nl_api', 'nl_media_scanner')"
    Result "reconfirmation_finale_aucune_ecriture" ($douze2 -eq $zeros -and $fp2 -eq $fp1 -and $act -eq "0" -and (Psql "SELECT version_num FROM alembic_version") -eq "0012_enrollment_learning_journey") "douze=[$douze2] compteurs identiques=$($fp2 -eq $fp1) sessions=$act"
    if (-not $script:results["reconfirmation_finale_aucune_ecriture"]) { RestoreWriters; Log "ARRÊT : la base a changé depuis la sauvegarde ; 0013 n'est PAS appliquée."; [void](Summary); exit 5 }

    Log "    application de 0013 (conteneur migrate reconstruit, connexion d'administration)…"
    docker compose build migrate 2>&1 | Out-Null
    $mig = (docker compose run --rm --no-deps -T migrate 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $migCode = $LASTEXITCODE
    $rev2 = Psql "SELECT version_num FROM alembic_version"
    foreach ($l in ($mig -split "`n" | Where-Object { $_ -match 'Running upgrade|ERROR|Erreur|exception' } | Select-Object -Last 6)) { Log "    $l" }
    Result "migration_0013_appliquee" ($migCode -eq 0 -and $rev2 -eq "0013_assessment_versioning") "code=$migCode révision=$rev2"
    if (-not $script:results["migration_0013_appliquee"]) {
        RestoreWriters
        Log "ARRÊT : application de 0013 en échec. AUCUN downgrade n'est tenté sur la base de travail ; la transaction de"
        Log "migration est annulée par PostgreSQL ; base et sauvegarde $(if ($bk) { $bk.backup.archive }) conservées pour diagnostic."
        [void](Summary); exit 5
    }
    Log "    redémarrage de la pile (images reconstruites)…"
    docker compose --profile media up -d --wait --build 2>&1 | Out-Null
    $back = @($WRITERS | Where-Object { $initial[$_] -eq 'running' -and (SvcState $_) -ne 'running' })
    Result "pile_redemarree" ($back.Count -eq 0) "non redémarrés=$($back -join ',')"
}

# -----------------------------------------------------------------------------
# 4. Contrôles SQL réels après 0013 et sondes adversariales nl_api
# -----------------------------------------------------------------------------
Log ""; Log ">>> Contrôles SQL réels après 0013 (lecture seule)"
$raw = @(docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -At -v ON_ERROR_STOP=1 -f /database/checks/post_2_3_1.sql 2>&1 | ForEach-Object { "$_" })
Result "controles_sql_executes" ($LASTEXITCODE -eq 0) "$($raw.Count) lignes"
foreach ($l in $raw) { Add-Content -Path $script:log -Value ("    sql " + (Mask $l)) -Encoding UTF8 }
function Val([string]$k) { ($raw | Where-Object { $_ -like "$k|*" } | Select-Object -First 1) -replace "^$([regex]::Escape("$k|"))", "" }
Result "revision_0013_une_tete" ((Val "alembic|revision") -eq "0013_assessment_versioning" -and (Val "alembic|tetes") -eq "1") "$(Val 'alembic|revision') têtes=$(Val 'alembic|tetes')"
Result "84_tables" ((Val "schema|tables") -eq "84") (Val "schema|tables")
$vides = @($raw | Where-Object { $_ -like "vides|*" })
Result "dix_sept_tables_evaluation_vides" ($vides.Count -eq 17 -and @($vides | Where-Object { $_ -notmatch '\|0$' }).Count -eq 0) "$($vides.Count) tables ; non vides : $(@($vides | Where-Object { $_ -notmatch '\|0$' }) -join ' ')"
Result "role_nl_assessment_owner_minimal" ((Val "role|nl_assessment_owner") -eq "login=0 super=0 createdb=0 createrole=0 replication=0 bypassrls=0 inherit=0" -and (Val "role|appartenances") -eq "0" -and (Val "role|objets_possedes") -eq "0" -and (Val "role|privileges_recus") -eq "0") "$(Val 'role|nl_assessment_owner') ; appartenances=$(Val 'role|appartenances') objets=$(Val 'role|objets_possedes') privilèges=$(Val 'role|privileges_recus') (aucun privilège anticipé de 2.3.2)"
$keys = @($raw | Where-Object { $_ -match '^corrige\|(answers\.(is_correct|match_key|correct_order|feedback_i18n)|questions\.explanation_i18n)\|' })
Result "corriges_illisibles_par_nl_api_catalogue" ($keys.Count -eq 5 -and @($keys | Where-Object { $_ -notmatch '\|0$' }).Count -eq 0 -and (Val "corrige|table_select_answers_questions") -eq "0" -and (Val "corrige|answers.text_i18n") -eq "1") ($keys -join ' ')
$wr = @($raw | Where-Object { $_ -like "ecriture_api|*" })
Result "aucune_ecriture_directe_nl_api" ($wr.Count -eq 12 -and @($wr | Where-Object { $_ -notmatch '\|0$' }).Count -eq 0) "$($wr.Count) tables ; ouvertes : $(@($wr | Where-Object { $_ -notmatch '\|0$' }) -join ' ')"
$fn = @($raw | Where-Object { $_ -like "fonction|*" })
$fnOk = $fn.Count -eq 4 -and @($fn | Where-Object { $_ -notmatch 'api=1 public=0 owner=nl_owner path=search_path=public, pg_temp$' }).Count -eq 0 `
    -and @($fn | Where-Object { $_ -match '^fonction\|(nl_question_objective_set|nl_question_retract|nl_publish_cited_quiz_versions)\|secdef=1' }).Count -eq 3
Result "fonctions_controlees_verrouillees" $fnOk ($fn -join ' ; ')
Result "aucune_fk_cascade_ni_set_null_protegee" ((Val "fk_destructives|protegees") -eq "0") (Val "fk_destructives|protegees")
Result "tout_appartient_a_nl_owner" ((Val "proprietaires|hors_nl_owner") -eq "0") (Val "proprietaires|hors_nl_owner")
Log "    inventaire après : FK=$(Val 'inventaire|cles_etrangeres') index=$(Val 'inventaire|index') déclencheurs=$(Val 'inventaire|declencheurs') fonctions=$(Val 'inventaire|fonctions') security_definer=$(Val 'inventaire|security_definer') (avant 0013 : 200 / 196 / 102 / 102 / 13)"
$verify = (docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -v ON_ERROR_STOP=1 -f /database/checks/verify_head.sql 2>&1 | ForEach-Object { "$_" }) -join " "
Result "verify_head_84_tables" ($LASTEXITCODE -eq 0 -and $verify -match "OK : 84 tables") (($verify -replace '\s+', ' ').Trim())

Log ""; Log ">>> Sondes adversariales en connexion nl_api réelle (zéro ligne visée, refus attendus)"
$probes = [ordered]@{
    "lecture_is_correct"          = "SELECT is_correct FROM answers LIMIT 0"
    "lecture_match_key"           = "SELECT match_key FROM answers LIMIT 0"
    "lecture_explanation"         = "SELECT explanation_i18n FROM questions LIMIT 0"
    "lecture_table_answers"       = "SELECT * FROM answers LIMIT 0"
    "ecriture_question_objectives" = "INSERT INTO question_objectives (question_id, objective_id, linked_by) SELECT id, id, id FROM users WHERE false"
    "ecriture_exam_attempts"      = "UPDATE exam_attempts SET passed = true WHERE false"
    "ecriture_retraits"           = "DELETE FROM question_safety_retractions WHERE false"
    "troncature_quiz_versions"    = "TRUNCATE quiz_versions"
    "elevation_role"              = "SET ROLE nl_assessment_owner"
}
$denied = 0
foreach ($k in $probes.Keys) {
    $o = ApiPsql $probes[$k]
    $ok = $o -match 'permission denied|droit refusé|must be member|must be owner'
    if ($ok) { $denied++ }
    Log "    $k : $(if ($ok) { 'refusé' } else { "NON REFUSÉ ($o)" })"
}
$conn = ApiPsql "SELECT current_user || '|' || count(*) FROM pg_tables WHERE schemaname = 'public'"
Result "sondes_adversariales_nl_api_refusees" ($denied -eq $probes.Count -and $conn -like "nl_api|*") "$denied/$($probes.Count) refusées (connexion : $($conn -replace '\|.*$', ''))"
$display = ApiPsql "SELECT count(text_i18n) FROM answers"
Result "affichage_options_toujours_lisible" ($display -match '^\d+$') "SELECT text_i18n → $display"

# -----------------------------------------------------------------------------
# 5. Tests SQL 2.3.1 sur un PostgreSQL de TEST JETABLE (EV-3) ; équivalence du schéma ; refus du cluster applicatif
# -----------------------------------------------------------------------------
function Snap { @(docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -At -v ON_ERROR_STOP=1 -f /database/checks/app_roles_snapshot.sql 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^(role:|proprietaires_et_acl\|)' }) }
function SnapSame($a, $b) { ($a.Count -gt 0) -and ($a.Count -eq $b.Count) -and (@(Compare-Object $a $b).Count -eq 0) }
$snapBefore = Snap   # empreintes gardées en mémoire, jamais affichées ni journalisées
Log ""; Log ">>> Empreintes des comptes du cluster applicatif relevées ($($snapBefore.Count) éléments : rôles nl_*, administrateur, propriétaires et ACL)"
$roleChk = ((docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -At -v ON_ERROR_STOP=1 -f /database/checks/role_assessment_owner.sql 2>&1 | ForEach-Object { "$_" }) | Where-Object { $_ -and $_ -notin @('BEGIN', 'ROLLBACK') } | Select-Object -Last 1)
Result "role_nl_assessment_owner_conforme_regles_strictes" ($roleChk -eq "conforme") "$roleChk (rôle Windows existant, règles de la garde corrigée de 0013)"

Log ""; Log ">>> Tests SQL 2.3.1 sur un PostgreSQL de TEST JETABLE (positifs, adversariaux, concurrence, rôle, garde EV-3)"
$iso = Start-NlIsolatedPostgres -Root $root -AppPgUser $PGU -AppPgDb $PGDB
Result "cluster_de_test_isole_pret" $iso.Ok "$($iso.Name) ; identifiant système différent de la pile : $($iso.Ok) $($iso.Error)"
Invoke-NlIsolatedPsql $iso "CREATE DATABASE nl_schema_b" | Out-Null
$isoEnv = Get-NlIsolatedEnv $iso "nl_schema_b"
$cid = (docker create -v "${root}:/repo" -w /repo --network nurselearn_default @isoEnv `
    -e PYTHONDONTWRITEBYTECODE=1 -e DEBIAN_FRONTEND=noninteractive `
    python:3.12-slim sh -c "apt-get update -qq >/dev/null && apt-get install -y -qq postgresql-client >/dev/null && cd services/api && pip install -q --disable-pip-version-check --root-user-action=ignore -e '.[dev]' && alembic upgrade head >/dev/null && python -m app.seed >/dev/null && cd /repo && python -m pytest -v -rs -p no:cacheprovider -p no:logging database/tests/test_isolation_guard.py database/tests/test_assessment_0013.py database/tests/test_assessment_0013_hardening.py database/tests/test_security_definer_search_path.py database/tests/test_assessment_numeric_contract.py database/tests/test_postgres_roles.py database/tests/test_business_rules.py database/tests/test_enrollments_learning_journey.py ; echo NL_PYTEST=`$?" 2>&1).Trim()
$pyOut = (docker start -a $cid 2>&1 | Out-String)
docker rm $cid 2>&1 | Out-Null
$status = ' (PASSED|FAILED|SKIPPED|ERROR|XFAIL|XPASS)(\s+\[|\s*$)'
function StatusOf([string]$l) { $m = [regex]::Match($l, $status); if ($m.Success) { $m.Groups[1].Value } else { '' } }
$lines = @($pyOut -split "`n" | Where-Object { $_ -match '^\S+::test_.+? (PASSED|FAILED|SKIPPED|ERROR|XFAIL|XPASS)(\s+\[|\s*$)' } | ForEach-Object { $_.Trim() })
foreach ($l in ($pyOut -split "`n" | Where-Object { $_ -match '^=+ .*(passed|failed|error).* =+$|REFUS \(EV-3\)' })) { Log "    $(Mask $l.Trim())" }
foreach ($l in ($lines | Where-Object { (StatusOf $_) -cne 'PASSED' })) { Log "    $l" }
function FileTests([string]$file) { @($lines | Where-Object { $_ -match [regex]::Escape($file) }) }
function AllPassed([object[]]$set, [int]$min) { $set.Count -ge $min -and @($set | Where-Object { (StatusOf $_) -cne 'PASSED' }).Count -eq 0 }
$own = FileTests 'test_assessment_0013.py'
Result "tests_sql_2_3_1" (AllPassed $own 37) "$($own.Count) tests (S-01…S-48, T-67…T-75, M1, M2 RESTRICT, concurrence, 3 000 cas numériques, up/down/up)"
$adv = @($own | Where-Object { $_ -match 'test_s0[1-9]|test_s1[0-9]|test_s2[0-5]|test_s4[0-3]|escalation|direct_writes|race|concurr' })
Result "tests_adversariaux_2_3_1" (AllPassed $adv 10) "$($adv.Count) tests adversariaux (corrigés, lectures indirectes, écritures directes, élévation, courses)"
$hard = FileTests 'test_assessment_0013_hardening.py'
Result "tests_garde_verrouillee_concurrence" (AllPassed @($hard | Where-Object { $_ -match 'guard|write_transaction|insert_after|rollback_of' }) 6) "$(@($hard | Where-Object { $_ -match 'guard|write_transaction|insert_after|rollback_of' }).Count) tests à connexions indépendantes (EX-44)"
Result "tests_role_preexistant_strict" (AllPassed @($hard | Where-Object { $_ -match 'role|privileges' }) 10) "$(@($hard | Where-Object { $_ -match 'role|privileges' }).Count) tests (EX-45)"
Result "tests_garde_isolation_ev3" (AllPassed (FileTests 'test_isolation_guard.py') 13) "$((FileTests 'test_isolation_guard.py').Count) tests (EX-46)"
Result "tests_security_definer_et_contrat_numerique" ((AllPassed (FileTests 'test_security_definer_search_path.py') 8) -and (AllPassed (FileTests 'test_assessment_numeric_contract.py') 3)) "SECURITY DEFINER $((FileTests 'test_security_definer_search_path.py').Count), contrat numérique $((FileTests 'test_assessment_numeric_contract.py').Count)"
Result "tests_sql_voisins_non_regression" ((AllPassed (FileTests 'test_postgres_roles.py') 10) -and (AllPassed (FileTests 'test_business_rules.py') 1) -and (AllPassed (FileTests 'test_enrollments_learning_journey.py') 24)) "D14 $((FileTests 'test_postgres_roles.py').Count), règles métier $((FileTests 'test_business_rules.py').Count), inscriptions $((FileTests 'test_enrollments_learning_journey.py').Count)"

# Équivalence : schéma Windows (0013 appliquée en première version) contre installation NEUVE (Alembic, 0013 corrigée).
function NormSchema($text) { @($text -split "`n" | ForEach-Object { $_.TrimEnd("`r") } | Where-Object { $_ -and $_ -notmatch '^(--|\\(un)?restrict |SET |SELECT pg_catalog\.set_config)' }) }
$schemaA = NormSchema ((docker compose exec -T postgres pg_dump -s -U $PGU $PGDB 2>&1) -join "`n")
$schemaB = NormSchema ((docker exec -e "PGPASSWORD=$($iso.Password)" $iso.Name pg_dump -h 127.0.0.1 -s -U $iso.User nl_schema_b 2>&1) -join "`n")
$schemaDiff = @(Compare-Object $schemaA $schemaB)
foreach ($dl in ($schemaDiff | Select-Object -First 8)) { Log "    écart $($dl.SideIndicator) $($dl.InputObject)" }
Result "schema_windows_equivalent_0013_corrigee" ($schemaA.Count -gt 1000 -and $schemaDiff.Count -eq 0) "$($schemaA.Count) lignes (tables, colonnes, contraintes, index, déclencheurs, fonctions, propriétaires, ACL et privilèges de colonnes, SECURITY DEFINER) ; écarts : $($schemaDiff.Count)"
$revB = Invoke-NlIsolatedPsql $iso "SELECT version_num FROM alembic_version" "nl_schema_b"
Result "revision_alembic_identique" ($revB -eq "0013_assessment_versioning" -and (Psql "SELECT version_num FROM alembic_version") -eq "0013_assessment_versioning") "Windows et installation neuve : $revB"
Stop-NlIsolatedPostgres $iso
Result "cluster_de_test_supprime" (-not ((docker ps -a --format '{{.Names}}' 2>$null) -contains $iso.Name)) $iso.Name

# Refus démontré : une suite privilégiée visant VOLONTAIREMENT le cluster applicatif est arrêtée par la garde AVANT
# toute instruction (lecture seule du catalogue), sans aucune modification de mot de passe ni de rôle.
$fakeToken = New-NlRandomHex 32
$refusal = (docker run --rm -v "${root}:/repo" -w /repo --network nurselearn_default `
    -e NL_TEST_PGHOST=postgres -e NL_TEST_PGPORT=5432 -e "NL_TEST_PGUSER=$PGU" -e "PGPASSWORD=$PGPW" -e "NL_TEST_CLUSTER_TOKEN=$fakeToken" `
    -e PYTHONDONTWRITEBYTECODE=1 -e DEBIAN_FRONTEND=noninteractive python:3.12-slim `
    sh -c "apt-get update -qq >/dev/null && apt-get install -y -qq postgresql-client >/dev/null && pip install -q --disable-pip-version-check --root-user-action=ignore 'pytest>=8,<10' 'psycopg[binary]>=3.2,<4' && python -m pytest -q -p no:cacheprovider database/tests/test_postgres_roles.py database/tests/test_media_scanner_role.py ; echo NL_GUARD=`$?" 2>&1 | Out-String)
$guardLine = ($refusal -split "`n" | Where-Object { $_ -match 'REFUS \(EV-3\)' } | Select-Object -First 1)
$snapAfterRefusal = Snap
Result "garde_refuse_le_cluster_applicatif" ($refusal -match 'NL_GUARD=3' -and $guardLine -and -not ($refusal -match '\d+ passed')) "$(Mask "$guardLine".Trim())"
Result "comptes_inchanges_apres_refus" (SnapSame $snapBefore $snapAfterRefusal) "empreintes comparées en mémoire (attributs, appartenances, réglages, vérificateurs, propriétaires, ACL)"

# Connexions de service de la pile toujours fonctionnelles (aucun test ne s'exécute plus sur ce cluster).
$scanOk = (docker compose exec -T -e "PGPASSWORD=$($envVars['MEDIA_SCANNER_DB_PASSWORD'])" postgres psql -h 127.0.0.1 -U nl_media_scanner -d $PGDB -X -q -At -c "SELECT current_user" 2>&1 | Out-String).Trim()
$apiOk = ApiPsql "SELECT current_user"
Result "connexions_de_service_intactes_apres_tests" ($scanOk -eq "nl_media_scanner" -and $apiOk -eq "nl_api") "nl_media_scanner=$scanOk ; nl_api=$apiOk"

# -----------------------------------------------------------------------------
# 6. Non-régression complète (2.2.6-a → 2.2.4 → … → 1.2) et audits de dépendances
# -----------------------------------------------------------------------------
# Constat des passages du 2026-12-02 et du 2026-12-03 : juste après la reconstruction de la pile ou les tests SQL
# (forte charge mémoire dans WSL), le diagnostic du worker ne lisait momentanément pas la version des signatures
# chargées par clamd, et le contrôle préalable de la chaîne bloquait. On ATTEND ici (lecture seule, 15 min au plus)
# que le diagnostic réponde ; aucun seuil n'est modifié : le contrôle préalable de la chaîne reste bloquant.
Log ""; Log ">>> Attente de la disponibilité de ClamAV avant la chaîne (diagnostic du worker, lecture seule)"
$clamReady = $false; $clamRaw = ""; $clamWait = Get-Date
for ($i = 0; $i -lt 60; $i++) {
    $clamRaw = (docker compose exec -T media-worker python -m app.workers.media_scan --self-check 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $cj = Json $clamRaw
    if ($cj -and "$($cj.signature_version)" -match '^\d+$') { $clamReady = $true; break }
    Start-Sleep -Seconds 15
}
$waited = [math]::Round(((Get-Date) - $clamWait).TotalSeconds)
if (-not $clamReady) { foreach ($l in (($clamRaw -split "`n") | Where-Object { $_.Trim() } | Select-Object -Last 8)) { Log "    diagnostic : $l" } }
Result "clamav_disponible_avant_chaine" $clamReady "signatures chargées=$(if ($clamReady) { $cj.signature_version } else { 'illisibles' }) après $waited s d'attente"

Log ""; Log ">>> Non-régression : scripts\validate-phase2.2.6a.ps1 (et toute la chaîne antérieure)"
$regStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\validate-phase2.2.6a.ps1" | Out-Null
$reg = Get-ChildItem "$logDir\phase2.2.6a-*.log" -ErrorAction SilentlyContinue | Where-Object { $_.CreationTime -ge $regStart } | Sort-Object LastWriteTime | Select-Object -Last 1
if (-not $reg) {
    Result "non_regression_2_2_6a_et_anterieures" $false "aucun nouveau journal"
    Result "sauvegarde_worker_arrete_non_redemarre" $false "non exécuté : jamais présenté comme réussi"
} else {
    $summary = Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "^Total : (\d+) contrôles 2\.2\.6-a.*, (\d+) échec" | Select-Object -Last 1
    $fails = if ($summary) { [int]$summary.Matches[0].Groups[2].Value } else { -1 }
    Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "=> \[FAIL\]" | ForEach-Object { Log "    $($_.Line.Trim())" }
    Result "non_regression_2_2_6a_et_anterieures" ($fails -eq 0) "$($summary.Line) — journal $($reg.Name)"
    foreach ($l in (Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "playwright_29_parcours|non_regression_2_2_4|sauvegarde_worker_arrete_non_redemarre|vitest_editorial|pytest_2_2_6a" | ForEach-Object { $_.Line.Trim() })) { Log "    $l" }
    $bk2 = Select-String -Encoding UTF8 -Path $reg.FullName -Pattern "=> \[(PASS|FAIL)\] sauvegarde_worker_arrete_non_redemarre" | Select-Object -Last 1
    Result "sauvegarde_worker_arrete_non_redemarre" ([bool]($bk2 -and $bk2.Matches[0].Groups[1].Value -eq "PASS")) "$(if ($bk2) { $bk2.Line.Trim() } else { 'ligne absente du journal de ce passage : NON exécuté' })"
    # Sous-journaux du même passage : 22 parcours apprenant, 24 médias, EICAR, D14, R3, restauration isolée.
    $subs = @(Get-ChildItem "$logDir\*.log" -ErrorAction SilentlyContinue | Where-Object { $_.CreationTime -ge $regStart -and $_.Name -match '^(phase(1\.2|2\.[0-9.]+[a-e]?)|d14|r3)-\d{8}-\d{6}\.log$' })
    Log "    journaux de la chaîne : $(@($subs | ForEach-Object { $_.Name }) -join ', ')"
    $want = [ordered]@{
        "playwright_22_parcours" = "parcours_apprenant_22"; "playwright_24_parcours" = "parcours_medias_24"; "eicar_detecte_par_clamav_reel" = "eicar_clamav_reel";
        "restauration_isolee_conforme" = "restauration_isolee_2_2_3e"; "web_typecheck_lint_format" = "typescript_eslint_prettier"; "web_build_production" = "build_web"
    }
    foreach ($p in $want.Keys) {
        $hit = @($subs | ForEach-Object { Select-String -Encoding UTF8 -Path $_.FullName -Pattern "=> \[(PASS|FAIL)\] \S*$p" } | Select-Object -Last 1)
        $okp = [bool]($hit.Count -and @($subs | ForEach-Object { Select-String -Encoding UTF8 -Path $_.FullName -Pattern "=> \[FAIL\] \S*$p" }).Count -eq 0)
        Result "chaine_$($want[$p])" $okp "$(if ($hit.Count) { $hit[0].Line.Trim() } else { 'ligne absente : NON exécuté' })"
    }
}
Log ""; Log ">>> Audits de dépendances (npm audit, pip-audit) — aucune vulnérabilité élevée ou critique"
$na = (docker run --rm -v "${root}:/repo" -w /repo/apps/web node:22-bookworm sh -c "npm audit --package-lock-only --audit-level=high >/tmp/a 2>&1; c=`$?; tail -n 3 /tmp/a; echo NL_AUDIT=`$c" 2>&1 | Out-String)
Result "npm_audit" ($na -match 'NL_AUDIT=0') ((($na -replace "`r", '' -split "`n") | Where-Object { $_.Trim() -and $_ -notmatch '^npm notice' } | Select-Object -Last 2) -join ' ')
$pa = (docker run --rm -v "${root}:/repo" -w /repo/services/api -e PIP_DISABLE_PIP_VERSION_CHECK=1 -e PYTHONDONTWRITEBYTECODE=1 python:3.12-slim sh -c "pip install -q --retries 10 --timeout 120 --root-user-action=ignore -e '.[dev]' pip-audit >/dev/null 2>&1 && pip freeze --exclude-editable > /tmp/req.txt && pip-audit --strict --timeout 60 --disable-pip --no-deps -r /tmp/req.txt; echo NL_PIPAUDIT=`$?" 2>&1 | Out-String)
Result "pip_audit" ($pa -match 'NL_PIPAUDIT=0') ((($pa -replace "`r", '' -split "`n") | Where-Object { $_.Trim() -and $_ -notmatch '^npm notice' } | Select-Object -Last 2) -join ' ')

# -----------------------------------------------------------------------------
# 7. Sauvegarde et restauration isolée APRÈS 0013
# -----------------------------------------------------------------------------
Log ""; Log ">>> Sauvegarde et restauration isolée après 0013 (verify_head 84 tables exécuté dans la base restaurée)"
$aStart = Get-Date
powershell -ExecutionPolicy Bypass -File "$root\scripts\backup-restore-media.ps1" | Out-Null
$aCode = $LASTEXITCODE
$aj = Get-ChildItem "$logDir\backup-restore-*.json" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $aStart } | Sort-Object LastWriteTime | Select-Object -Last 1
$ak = $null; try { $ak = Get-Content $aj.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $ak = $null }
$vh = if ($ak -and $ak.restauration) { "$($ak.restauration.verify_head_detail)" } else { "" }
Result "sauvegarde_restauration_apres_0013" ($aCode -eq 0 -and $ak -and $ak.ok -and $ak.restauration.ok) "code=$aCode archive=$(if ($ak) { $ak.backup.archive } else { '?' }) — $(if ($aj) { $aj.Name } else { 'résultat absent' })"
Result "restauration_privileges_nl_api_sans_exces" ($ak -and $ak.restauration.verify_head -and $vh -match '84 tables' -and $ak.restauration.permissions_d14_conservees) "verify_head restauré : $vh ; permissions D14 : $(if ($ak) { $ak.restauration.permissions_d14_conservees })"

# -----------------------------------------------------------------------------
# 8. Intégrité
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
$ev = (CountsOf ($DOUZE + $CINQ))
Result "tables_evaluation_toujours_vides" ($ev -eq ((@($DOUZE + $CINQ) | ForEach-Object { "0" }) -join " ")) "[$ev] (aucune donnée d'évaluation créée par la validation)"
Result "toujours_0013_et_84_tables" ((Psql "SELECT version_num FROM alembic_version") -eq "0013_assessment_versioning" -and (Psql $TABLES) -eq "84") ""
$med = Psql "SELECT count(*) FROM program_releases r JOIN programs p ON p.id = r.program_id WHERE p.is_medical AND r.status = 'published'"
Result "aucune_publication_medicale" ($med -eq "0") "éditions médicales publiées = $med"
$pilot = Psql "SELECT status FROM programs WHERE code = 'pab-qc-socle'"
Result "pilote_pab_en_brouillon" ($pilot -eq "draft") $pilot
$envLeak = 0
$diff = (git diff origin/main...HEAD 2>$null | Out-String)
foreach ($s in ($script:secrets | Where-Object { $_ -and $_.Length -ge 12 })) { if ($diff.Contains($s)) { $envLeak++ } }
$tracked = (git ls-files 2>$null | Where-Object { $_ -match '(^|/)\.env$|\.pem$|id_rsa|credentials|\.nlbk$' }) -join " "
Result "aucun_secret_dans_git" ($envLeak -eq 0 -and [string]::IsNullOrWhiteSpace($tracked)) "valeurs de .env dans le diff=$envLeak ; fichiers sensibles suivis=$tracked"
# EV-3 : comptes et privilèges du cluster applicatif inchangés sur TOUT le passage (suites privilégiées comprises).
$snapEnd = Snap
# Le passage relance la pile (conteneur `migrate` : app.seed redéfinit les mots de passe de nl_api et
# nl_media_scanner à partir de .env, ce qui RE-SALE leur vérificateur sans changer le mot de passe). Attributs,
# appartenances, réglages, propriétaires et ACL doivent être identiques ; un vérificateur différent n'est admis
# que pour ces deux comptes ET si une connexion avec le mot de passe de .env réussit (mot de passe inchangé).
$diffKeys = @(Compare-Object $snapBefore $snapEnd | ForEach-Object { ($_.InputObject -split '\|')[0] } | Sort-Object -Unique)
$scanPw = $envVars['MEDIA_SCANNER_DB_PASSWORD']
$loginOk = @{
    "role:nl_api:verificateur" = ((ApiPsql "SELECT current_user") -eq "nl_api")
    "role:nl_media_scanner:verificateur" = (((docker compose exec -T -e "PGPASSWORD=$scanPw" postgres psql -h 127.0.0.1 -U nl_media_scanner -d $PGDB -X -q -At -c "SELECT current_user" 2>&1) | Out-String).Trim() -eq "nl_media_scanner")
}
$resalted = @($diffKeys | Where-Object { $loginOk.ContainsKey($_) -and $loginOk[$_] })
$unexpected = @($diffKeys | Where-Object { $_ -notin $resalted })
Result "comptes_applicatifs_inchanges_fin_de_passage" ($snapEnd.Count -eq $snapBefore.Count -and $unexpected.Count -eq 0) "$($snapBefore.Count) éléments ; écarts inattendus : $(if ($unexpected.Count) { $unexpected -join ', ' } else { 'aucun' }) ; vérificateurs re-salés par le provisionnement, mot de passe inchangé (connexion vérifiée) : $(if ($resalted.Count) { $resalted -join ', ' } else { 'aucun' })"
$scanEnd = Json ((docker compose exec -T media-worker python -m app.workers.media_scan --self-check 2>&1 | ForEach-Object { "$_" }) -join "`n")
Result "worker_antivirus_fonctionnel_fin" ($scanEnd -and "$($scanEnd.signature_version)" -match '^\d+$' -and $scanEnd.identity[0] -eq 'nl_media_scanner') "identité=$(if ($scanEnd) { $scanEnd.identity[0] }) signatures=$(if ($scanEnd) { $scanEnd.signature_version })"
$artificial = Psql "SELECT count(*) FROM media_assets a WHERE a.state = 'clean' AND NOT EXISTS (SELECT 1 FROM media_scan_events e WHERE e.media_id = a.id AND e.result = 'clean')"
Result "aucun_verdict_antivirus_artificiel" ($artificial -eq "0") "médias « clean » sans verdict d'analyse enregistré : $artificial"
$remote = (git ls-remote --heads origin $branch 2>&1 | Out-String).Trim()
Result "branche_non_poussee" ([string]::IsNullOrWhiteSpace($remote)) $(if ($remote) { $remote } else { "absente de origin" })

$fail = Summary
if ($fail -gt 0) { exit 1 } else { exit 0 }
