# =============================================================================
# NurseLearn AI — Porte opérationnelle de la Phase 2.3.1 (LECTURE SEULE)
# Usage (PowerShell, racine du dépôt C:\NurseLearnAI-git, branche phase-2.3.1-assessment-model, pile démarrée) :
#   powershell -ExecutionPolicy Bypass -File .\scripts\gate-phase2.3.1.ps1
#
# Conditions O-3 à O-8 et O-10 de docs/PHASE2.3.1-READINESS.md § 8.2 :
#  - Git : branche, copie propre, verrous, main synchronisé, branche non poussée ;
#  - espace disque et état WSL (lecture seule) ;
#  - contrôle préalable EXISTANT scripts/preflight-phase2.2.4.ps1 (mémoire, Docker, services, ClamAV, fraîcheur
#    des signatures) : exigé à 0, jamais contourné ;
#  - base PostgreSQL RÉELLE : database/checks/gate_2_3_1.sql en transaction READ ONLY (douze tables, migration,
#    inventaire initial, audit des privilèges) puis database/checks/verify_head.sql ;
# La sauvegarde (O-9) n'est PAS faite ici : scripts/backup-restore-media.ps1, lancé séparément (une seule
# validation lourde à la fois). Ne modifie rien : aucune écriture, aucun redémarrage, aucune suppression.
# Code de sortie 0 seulement si toutes les conditions sont réunies.
# Journal : docs\validation-logs\gate-2.3.1-<date>.log (hors Git) ; inventaire complet dans le même journal.
# =============================================================================
$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = New-Object System.Text.UTF8Encoding $false   # texte SQL transmis à psql par le tube
$root = (Get-Location).Path
if (-not (Test-Path "$root\compose.yaml")) { Write-Error "Lancer depuis la racine du dépôt."; exit 2 }
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logDir = Join-Path $root "docs\validation-logs"
New-Item -ItemType Directory -Force $logDir | Out-Null
$script:log = Join-Path $logDir "gate-2.3.1-$stamp.log"
$script:results = [ordered]@{}
$script:secrets = @()
$MIN_DISK_GB = 15

function Mask([string]$text) { foreach ($s in $script:secrets) { if ($s -and $s.Length -ge 6) { $text = $text.Replace($s, "***") } }; return $text }
function Log([string]$msg) { $line = Mask $msg; Write-Host $line; Add-Content -Path $script:log -Value $line -Encoding UTF8 }
function Result([string]$name, [bool]$ok, [string]$detail = "") {
    $script:results[$name] = $ok
    $tag = if ($ok) { "PASS" } else { "FAIL" }
    Log "    => [$tag] $name $detail"
}
$envVars = @{}
Get-Content "$root\.env" | Where-Object { $_ -match '^\s*[A-Z0-9_]+=' } | ForEach-Object { $k, $v = $_ -split '=', 2; $envVars[$k.Trim()] = $v.Trim() }
foreach ($k in $envVars.Keys) { if ($k -match 'PASSWORD|SECRET|SIGNING|TOKEN|API_KEY|KEY' -and $envVars[$k]) { $script:secrets += $envVars[$k] } }
$PGU = if ($envVars['POSTGRES_USER']) { $envVars['POSTGRES_USER'] } else { "nurselearn" }
$PGDB = if ($envVars['POSTGRES_DB']) { $envVars['POSTGRES_DB'] } else { "nurselearn" }

Log "NurseLearn AI — porte opérationnelle 2.3.1 (lecture seule) — $(Get-Date -Format o)"

# 1. Git (O-3, O-4)
Log ""; Log ">>> 1. Git"
$branch = (git branch --show-current 2>$null)
$head = (git rev-parse --short HEAD 2>$null)
Result "branche_2_3_1" ($branch -eq "phase-2.3.1-assessment-model") "$branch @ $head"
$dirty = (git status --porcelain --untracked-files=no 2>$null | Out-String).Trim()
Result "copie_de_travail_propre" ([string]::IsNullOrWhiteSpace($dirty)) $dirty
$locks = @(Get-ChildItem -Path "$root\.git" -Recurse -Filter "*.lock" -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName.Substring($root.Length + 1) })
Result "aucun_verrou_git" ($locks.Count -eq 0) ($locks -join " ")
$remoteMain = ((git ls-remote --heads origin main 2>$null | Out-String).Trim() -split '\s+')[0]
$localMain = (git rev-parse main 2>$null)
Result "main_local_egal_distant" ($remoteMain -and $remoteMain -eq $localMain) "local=$($localMain.Substring(0,7)) distant=$(if ($remoteMain) { $remoteMain.Substring(0,7) } else { '?' })"
git merge-base --is-ancestor $localMain HEAD 2>$null
Result "branche_issue_de_main" ($LASTEXITCODE -eq 0) ""
$remoteBranch = (git ls-remote --heads origin $branch 2>&1 | Out-String).Trim()
Result "branche_non_poussee" ([string]::IsNullOrWhiteSpace($remoteBranch)) $(if ($remoteBranch) { $remoteBranch } else { "absente de origin" })

# 2. Disque et WSL (lecture seule)
Log ""; Log ">>> 2. Disque et WSL"
$drive = Get-PSDrive -Name ($root.Substring(0, 1))
$freeGb = [math]::Round($drive.Free / 1GB, 1)
Result "espace_disque" ($freeGb -ge $MIN_DISK_GB) "libre=$freeGb Go (exigé ≥ $MIN_DISK_GB)"
$wsl = (wsl.exe -l -v 2>&1 | Out-String) -replace "`0", ""
Log "    $(($wsl -split "`r?`n" | Where-Object { $_.Trim() }) -join ' | ')"
Result "wsl_docker_desktop_en_marche" ($wsl -match 'docker-desktop\s+Running') ""

# 3. Contrôle préalable existant (mémoire, Docker, services, ClamAV)
Log ""; Log ">>> 3. Contrôle préalable existant (scripts\preflight-phase2.2.4.ps1)"
$pfStart = Get-Date
& powershell -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\preflight-phase2.2.4.ps1" | Out-Null
$pfCode = $LASTEXITCODE
$pf = Get-ChildItem "$logDir\preflight-2.2.4-*.log" | Where-Object { $_.LastWriteTime -ge $pfStart } | Sort-Object LastWriteTime | Select-Object -Last 1
if ($pf) { Select-String -Encoding UTF8 -Path $pf.FullName -Pattern "=> \[FAIL\]|memoire_suffisante|signatures_fraiches|services_docker_sains" | ForEach-Object { Log "    $($_.Line.Trim())" } }
Result "controle_prealable_conditions_reunies" ($pfCode -eq 0) "code=$pfCode — journal $(if ($pf) { $pf.Name } else { 'absent' })"

# 4. Base réelle (O-6, O-7, O-8, O-10)
Log ""; Log ">>> 4. Base PostgreSQL réelle (transaction en lecture seule)"
$raw = @(docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -At -F '|' -v ON_ERROR_STOP=1 -f /database/checks/gate_2_3_1.sql 2>&1 | ForEach-Object { "$_" })
$sqlOk = ($LASTEXITCODE -eq 0)
foreach ($l in $raw) { Add-Content -Path $script:log -Value ("    sql " + (Mask $l)) -Encoding UTF8 }
Result "audit_sql_execute" $sqlOk "$($raw.Count) lignes (détail dans le journal)"
function Val([string]$sec, [string]$key) { ($raw | Where-Object { $_ -like "$sec|$key|*" } | Select-Object -First 1) -replace "^$([regex]::Escape("$sec|$key|"))", "" }
$douze = @($raw | Where-Object { $_ -like "douze|*" })
foreach ($l in $douze) { Log "    $l" }
$nonVides = @($douze | Where-Object { ($_ -split '\|')[2] -ne "0" })
Result "douze_tables_listees" ($douze.Count -eq 12) "$($douze.Count) tables"
Result "douze_tables_vides" ($douze.Count -eq 12 -and $nonVides.Count -eq 0) $(if ($nonVides.Count) { "NON VIDES : " + ($nonVides -join ' ') + " — ARRÊT : aucune suppression, stratégie de conservation à présenter" } else { "0 ligne dans chacune" })
Result "une_seule_tete_alembic" ((Val "alembic" "tetes") -eq "1") (Val "alembic" "tetes")
Result "migration_0012" ((Val "alembic" "revision") -eq "0012_enrollment_learning_journey") (Val "alembic" "revision")
Result "79_tables" ((Val "schema" "tables") -eq "79") (Val "schema" "tables")
Result "aucune_table_0013" ((Val "schema" "tables_0013_presentes") -eq "aucune") (Val "schema" "tables_0013_presentes")
Result "role_nl_assessment_owner_absent" ((Val "roles" "nl_assessment_owner_existe") -eq "false") ""
foreach ($k in @("cles_etrangeres", "index", "declencheurs", "fonctions", "security_definer", "vues", "sequences", "roles_nl")) { Log "    inventaire $k = $(Val 'inventaire' $k)" }
$roles = @($raw | Where-Object { $_ -like "role|nl_*" })
foreach ($l in $roles) { Log "    $l" }
Result "roles_nl_sans_attribut_eleve" (@($roles | Where-Object { $_ -match 'super=t|createdb=t|createrole=t|replication=t|bypassrls=t' }).Count -eq 0 -and $roles.Count -ge 3) ""
Result "aucune_appartenance_entre_roles_nl" (($raw | Where-Object { $_ -like "appartenances|*" }) -like "appartenances|aucune|*") ""
Result "proprietaire_unique_nl_owner" ((Val "proprietaires" "objets_hors_nl_owner") -eq "aucun" -and (Val "proprietaires" "fonctions_hors_nl_owner") -eq "aucune") ""
$secdef = @($raw | Where-Object { $_ -like "secdef|*" })
Result "security_definer_verrouillees" ($secdef.Count -ge 13 -and @($secdef | Where-Object { $_ -match 'search_path=NON_FIXE|public=t' }).Count -eq 0) "$($secdef.Count) fonctions ; search_path fixé ; aucune exécutable par PUBLIC"
Result "aucun_temp_ni_create_applicatif" (@($raw | Where-Object { $_ -match '^base\|nl_(api|media_scanner)\|' -and $_ -match 'CREATE=t|TEMP=t' }).Count -eq 0) ""
Result "aucun_truncate_applicatif" (@($raw | Where-Object { $_ -like "truncate|*" -and $_ -notlike "*|aucun" }).Count -eq 0) ""
Result "aucune_delegation" ((Val "delegation" "grant_option") -eq "0") ""
Result "aucun_privilege_par_defaut" (($raw | Where-Object { $_ -like "privileges_par_defaut|*" }) -like "privileges_par_defaut|aucun|*") ""
Result "aucun_droit_de_table_public" ((Val "tables_privileges" "PUBLIC") -eq "0") ""
foreach ($l in @($raw | Where-Object { $_ -like "tables_privileges|*" -or $_ -like "corriges|*" -or $_ -like "sequences|*" -or $_ -like "schema_public|*" })) { Log "    $l" }
Log "    (avant 0013, les colonnes de corrigé sont lisibles par nl_api : risque R2 que 0013 traite)"
Result "aucune_publication_medicale" ((Val "metier" "editions_medicales_publiees") -eq "0") (Val "metier" "editions_medicales_publiees")
Result "pilote_pab_en_brouillon" ((Val "metier" "pilote_pab") -eq "draft") (Val "metier" "pilote_pab")
# Porte AVANT 0013 : la base doit être conforme à la tête 0012, donc vérifiée avec verify_head.sql de main (la
# version de cette branche exige 0013 et 84 tables ; elle sert après l'application).
$verify = (git show main:database/checks/verify_head.sql 2>$null | docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -v ON_ERROR_STOP=1 -f - 2>&1 | ForEach-Object { "$_" }) -join " "
Result "schema_conforme_verify_head" ($LASTEXITCODE -eq 0 -and $verify -match "OK : 79 tables") ($verify -replace '\s+', ' ')

# Synthèse
Log ""; Log "================ SYNTHÈSE porte 2.3.1 ================"
$fails = 0
foreach ($k in $script:results.Keys) { $ok = $script:results[$k]; if (-not $ok) { $fails++ }; Log ("{0,-50} {1}" -f $k, $(if ($ok) { "PASS" } else { "FAIL" })) }
Log "Total : $($script:results.Count) contrôles, $fails échec(s)"
Log "Prochaine étape si 0 échec : sauvegarde vérifiée (O-9) — powershell -ExecutionPolicy Bypass -File .\scripts\backup-restore-media.ps1"
Log "Journal : $script:log"
if ($fails -gt 0) { exit 1 } else { exit 0 }
