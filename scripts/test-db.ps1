# Lance les tests du schéma (database/tests et la chaîne de révisions) sur un PostgreSQL de TEST JETABLE.
# EV-3 (Phase 2.3.1) : ces suites exécutent des migrations et des instructions de cluster (rôles) ; elles ne visent
# JAMAIS le PostgreSQL de la pile. Prérequis : pile démarrée (docker compose up -d), Docker. Aucun Python local.
$ErrorActionPreference = "Continue"
. "$PSScriptRoot\nl-isolated-postgres.ps1"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = New-Object System.Text.UTF8Encoding $false
$root = (Get-Location).Path
if (-not (Test-Path "$root\compose.yaml")) { Write-Error "Lancer depuis la racine du dépôt."; exit 2 }
$vars = @{}; Get-Content .env | Where-Object { $_ -match "^\s*[A-Z_]+=" } | ForEach-Object { $k, $v = $_ -split "=", 2; $vars[$k.Trim()] = $v.Trim() }
$PGU = if ($vars["POSTGRES_USER"]) { $vars["POSTGRES_USER"] } else { "nurselearn" }
$PGDB = if ($vars["POSTGRES_DB"]) { $vars["POSTGRES_DB"] } else { "nurselearn" }
$iso = Start-NlIsolatedPostgres -Root $root -AppPgUser $PGU -AppPgDb $PGDB
if (-not $iso.Ok) { Write-Host "Cluster de test jetable indisponible : $($iso.Error)"; Stop-NlIsolatedPostgres $iso; exit 3 }
$isoEnv = @(); $e = Get-NlIsolatedEnv $iso "postgres"
for ($k = 0; $k -lt $e.Count; $k += 2) { if ($e[$k + 1] -notmatch '^(DATABASE_URL|NL_TEST_ADMIN_DATABASE_URL)=') { $isoEnv += @($e[$k], $e[$k + 1]) } }
try {
    docker run --rm --network nurselearn_default -v "${root}:/repo" -w /repo @isoEnv -e PYTHONDONTWRITEBYTECODE=1 python:3.12-slim `
        sh -c "apt-get update -qq >/dev/null && apt-get install -y -qq postgresql-client >/dev/null && pip install -q --disable-pip-version-check --root-user-action=ignore 'pytest>=8,<10' 'psycopg[binary]>=3.2,<4' && python -m pytest -q -rs -p no:cacheprovider database/tests services/api/tests/test_migrations.py"
    $code = $LASTEXITCODE
} finally {
    Stop-NlIsolatedPostgres $iso
}
exit $code
