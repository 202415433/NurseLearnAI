# =============================================================================
# NurseLearn AI — Validation CIBLÉE de la procédure de sauvegarde (worker d'analyse), 2.2.4
# Usage (PowerShell, racine du dépôt C:\NurseLearnAI-git, pile Docker démarrée, signatures fraîches) :
#   powershell -ExecutionPolicy Bypass -File .\scripts\validate-backup-worker-2.2.4.ps1
#
# Revalide scripts\backup-restore-media.ps1 après la correction de l'audit avant push (29/11) : un worker
# volontairement arrêté AVANT la sauvegarde n'est plus redémarré par elle.
#   T1  worker en marche, échec volontaire (-SimulateFailure) : pause gracieuse, reprise healthy ;
#   T2  worker arrêté AVANT : échec volontaire : la procédure ne l'arrête ni ne le redémarre ; il reste
#       arrêté ; ce script (et non la procédure) le relance ensuite et vérifie son état ;
#   T3  sauvegarde concurrente (verrou tenu) : refus code 3, worker non interrompu ;
#   T4  sauvegarde RÉELLE réussie (archive chiffrée + restauration isolée) : worker repris, base de
#       travail inchangée, tâches Redis conservées.
# Aucun volume, aucune donnée supprimés ; ClamAV n'est pas touché. Journal : docs\validation-logs\
# validate-backup-worker-<date>.log
# =============================================================================
$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = New-Object System.Text.UTF8Encoding $false
$root = (Get-Location).Path
if (-not (Test-Path "$root\compose.yaml")) { Write-Error "Lancer depuis la racine du dépôt (C:\NurseLearnAI-git)."; exit 2 }
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logDir = Join-Path $root "docs\validation-logs"; New-Item -ItemType Directory -Force $logDir | Out-Null
$log = Join-Path $logDir "validate-backup-worker-$stamp.log"
$results = [ordered]@{}
function Log([string]$m) { Write-Host $m; Add-Content -Path $script:log -Value $m -Encoding UTF8 }
function Result([string]$n, [bool]$ok, [string]$d = "") { $script:results[$n] = $ok; Log "    => [$(if ($ok) { 'PASS' } else { 'FAIL' })] $n $d" }
function WorkerState { (docker compose --profile media ps -a --format '{{.State}}/{{.Health}}' media-worker 2>$null | Out-String).Trim() }
function WaitHealthy { for ($i = 0; $i -lt 60; $i++) { $s = WorkerState; if ($s -match '^running/healthy') { return $s }; Start-Sleep -Seconds 5 }; return (WorkerState) }
function Backup([string[]]$extra) {
    $t = Get-Date
    powershell -ExecutionPolicy Bypass -File "$root\scripts\backup-restore-media.ps1" @extra 2>&1 | Out-Null
    $code = $LASTEXITCODE
    $f = Get-ChildItem "$logDir\backup-restore-*.json" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $t } | Sort-Object LastWriteTime | Select-Object -Last 1
    $j = if ($f) { try { Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null } } else { $null }
    return @{ Code = $code; J = $j }
}

Log "NurseLearn AI — validation ciblée de la sauvegarde (worker) — $(Get-Date -Format o)"
Log "Git : $(git branch --show-current) @ $(git rev-parse --short HEAD)"
$start = WaitHealthy
Result "worker_sain_au_depart" ($start -match '^running/healthy') $start

Log ""; Log ">>> T1 — worker en marche, échec volontaire"
$r = Backup @("-SimulateFailure")
$j = $r.J
Result "t1_pause_puis_reprise_apres_echec" ([bool]($j -and $j.echec_simule -and -not $j.ok -and $j.worker_pause.ok -and -not $j.worker_pause.deja_arrete -and $j.worker_reprise.ok -and -not $j.worker_reprise.non_redemarre -and $j.taches_redis_conservees)) "pause : $($j.worker_pause.etat_initial) -> $($j.worker_pause.etat) (code $($j.worker_pause.code_de_sortie)) ; reprise : $($j.worker_reprise.etat) ; Redis $($j.worker_pause.file_avant) -> $($j.worker_reprise.file_apres)"

Log ""; Log ">>> T2 — worker arrêté AVANT la sauvegarde, échec volontaire"
docker compose --profile media stop -t 300 media-worker 2>&1 | Out-Null
$before = WorkerState
$r = Backup @("-SimulateFailure")
$j = $r.J
$after = WorkerState
Result "t2_worker_arrete_non_redemarre" ([bool]($before -notmatch '^running' -and $j -and $j.worker_pause.deja_arrete -and $j.worker_reprise.non_redemarre -and $j.worker_reprise.ok -and $after -notmatch '^running')) "avant=$before ; après la procédure=$after ; deja_arrete=$($j.worker_pause.deja_arrete) non_redemarre=$($j.worker_reprise.non_redemarre)"
docker compose --profile media start media-worker 2>&1 | Out-Null   # relancé par CE script, qui l'avait arrêté
$back = WaitHealthy
Result "t2_worker_relance_par_le_script_de_test" ($back -match '^running/healthy') $back

Log ""; Log ">>> T3 — sauvegarde concurrente"
$lockPath = Join-Path $root "backups\.sauvegarde.lock"
$held = $null
try { $held = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None) } catch { $held = $null }
$w1 = WorkerState
$r = Backup @()
if ($held) { $held.Close() }
$w2 = WorkerState
Result "t3_sauvegarde_concurrente_refusee" ([bool]$held -and $r.Code -eq 3 -and $r.J -and $r.J.sauvegarde_concurrente_refusee -and $w1 -eq $w2 -and $w2 -match '^running/healthy') "code=$($r.Code) ; worker $w1 -> $w2"

Log ""; Log ">>> T4 — sauvegarde réelle réussie (archive chiffrée, restauration isolée)"
$r = Backup @()
$j = $r.J
Result "t4_sauvegarde_et_restauration_conformes" ([bool]($r.Code -eq 0 -and $j -and $j.ok -and $j.restauration.ok -and $j.base_de_travail_inchangee -and $j.aucun_volume_cree_ni_supprime)) "code=$($r.Code) ; restauration=$($j.restauration.ok) ; base inchangée=$($j.base_de_travail_inchangee) ; volumes=$($j.aucun_volume_cree_ni_supprime)"
Result "t4_worker_suspendu_puis_repris" ([bool]($j -and $j.worker_pause.ok -and -not $j.worker_pause.deja_arrete -and $j.worker_reprise.ok -and $j.taches_redis_conservees)) "pause : code $($j.worker_pause.code_de_sortie), analyses $($j.worker_pause.analyses_en_cours), sessions $($j.worker_pause.sessions_worker_ouvertes) ; reprise : $($j.worker_reprise.etat) auto-vérification=$($j.worker_reprise.auto_verification)"
$end = WaitHealthy
Result "worker_sain_a_la_fin" ($end -match '^running/healthy') $end

Log ""; Log "================ SYNTHÈSE ================"
foreach ($k in $results.Keys) { Log ("{0,-44} {1}" -f $k, $(if ($results[$k]) { "PASS" } else { "FAIL" })) }
$fails = @($results.Keys | Where-Object { -not $results[$_] })
Log "Total : $($results.Count) contrôles, $($fails.Count) échec(s) — journal $log"
exit $(if ($fails.Count) { 1 } else { 0 })
