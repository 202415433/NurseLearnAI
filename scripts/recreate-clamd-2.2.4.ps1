# =============================================================================
# NurseLearn AI — Recréation CIBLÉE du conteneur clamd (2.2.4, mission 3, autorisée le 28/11)
# Usage (PowerShell, racine du dépôt C:\NurseLearnAI-git) :
#   powershell -ExecutionPolicy Bypass -File .\scripts\recreate-clamd-2.2.4.ps1          # contrôles + confirmation
#   powershell -ExecutionPolicy Bypass -File .\scripts\recreate-clamd-2.2.4.ps1 -DryRun  # contrôles seuls
#
# Motif : la lecture COMPLÈTE du journal Docker du conteneur clamd s'arrête sur une entrée tronquée (arrêts
# brutaux du moteur Docker, 25/11) ; les contrôles « aucun secret dans les journaux » n'en lisent donc
# qu'une partie. Recréer le seul conteneur clamd lui redonne un journal Docker neuf et entièrement lisible.
#
# Commande unique, documentée et seule action :
#   docker compose --profile media up -d --no-deps --force-recreate clamd
# Ni la pile, ni aucun autre service, ni aucun volume ne sont recréés ou supprimés : les signatures
# (volume clamav-db) et le socket (volume clamav-sock) sont conservés ; aucun `down`, aucun `-v`,
# aucun `prune`. Ce qui disparaît avec l'ancien conteneur : son journal Docker et le fichier
# /var/log/clamav/clamd.log de sa couche inscriptible — tous deux SAUVEGARDÉS d'abord (backups\, hors Git).
#
# Avant : sauvegarde des journaux encore lisibles, volumes montés, configuration, signatures présentes,
#         aucune analyse en cours (sinon arrêt).
# Après : démarrage, état healthy, signatures présentes, version chargée = disque, socket, notification
#         FreshClam (rechargement effectif), worker, lisibilité complète du nouveau journal, absence de
#         secrets dans les journaux accessibles, volumes intacts.
# Journal : docs\validation-logs\recreate-clamd-<date>.log
# =============================================================================
param([switch]$DryRun)
$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = New-Object System.Text.UTF8Encoding $false

$root = (Get-Location).Path
if (-not (Test-Path "$root\compose.yaml")) { Write-Error "Lancer depuis la racine du dépôt (C:\NurseLearnAI-git)."; exit 2 }
if (-not (Test-Path "$root\.env")) { Write-Error ".env absent."; exit 2 }
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logDir = Join-Path $root "docs\validation-logs"; New-Item -ItemType Directory -Force $logDir | Out-Null
$log = Join-Path $logDir "recreate-clamd-$stamp.log"
$bk = Join-Path $root "backups\clamd-avant-recreation-$stamp"; New-Item -ItemType Directory -Force $bk | Out-Null
$results = [ordered]@{}
$secrets = @()
function Mask([string]$text) { foreach ($s in $script:secrets) { if ($s -and $s.Length -ge 6) { $text = $text.Replace($s, "***") } }; return $text }
function Log([string]$msg) { $line = Mask $msg; Write-Host $line; Add-Content -Path $script:log -Value $line -Encoding UTF8 }
function Result([string]$name, [bool]$ok, [string]$detail = "") {
    $script:results[$name] = $ok; $tag = if ($ok) { "PASS" } else { "FAIL" }; Log "    => [$tag] $name $detail"
}
function Json([string]$raw) { try { return (($raw -split "`r?`n" | Where-Object { $_ -match '^\s*\{' } | Select-Object -Last 1) | ConvertFrom-Json) } catch { return $null } }
function Dc([string]$svc, [string[]]$cmd, [string]$user = "") {
    $a = @('compose', '--profile', 'media', 'exec', '-T') + $(if ($user) { @('-u', $user) } else { @() }) + @($svc) + $cmd
    $out = (& docker @a 2>&1 | ForEach-Object { "$_" }) -join "`n"
    return @{ Code = $LASTEXITCODE; Out = $out.Trim() }
}
$envVars = @{}
Get-Content "$root\.env" | Where-Object { $_ -match '^\s*[A-Z0-9_]+=' } | ForEach-Object { $k, $v = $_ -split '=', 2; $envVars[$k.Trim()] = $v.Trim() }
foreach ($k in $envVars.Keys) { if ($k -match 'PASSWORD|SECRET|SIGNING|TOKEN|API_KEY' -and $envVars[$k]) { $script:secrets += $envVars[$k] } }
$PGU = if ($envVars['POSTGRES_USER']) { $envVars['POSTGRES_USER'] } else { "nurselearn" }
$PGDB = if ($envVars['POSTGRES_DB']) { $envVars['POSTGRES_DB'] } else { "nurselearn" }
function Psql([string]$sql) { (docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -At -c $sql 2>&1 | ForEach-Object { "$_" }) -join " " }
function DiskVer { $d = Dc freshclam @('sh', '-c', 'for f in daily.cld daily.cvd; do [ -s /var/lib/clamav/$f ] && sigtool --info /var/lib/clamav/$f && break; done'); (($d.Out -split "`n") | Where-Object { $_ -match '^Version:' } | ForEach-Object { ($_ -split '\s+')[1] } | Select-Object -First 1) }
function SelfCheck { Json ((docker compose exec -T media-worker python -m app.workers.media_scan --self-check 2>&1 | ForEach-Object { "$_" }) -join "`n") }
function Reloads { $r = Dc clamd @('sh', '-c', "grep -c 'Database correctly reloaded' /var/log/clamav/clamd.log 2>/dev/null || true"); if ("$($r.Out)" -match '^\d+$') { [int]$r.Out } else { -1 } }
function LeakCount([string]$text) { @($script:secrets | Where-Object { $_ -and $_.Length -ge 6 -and $text.Contains($_) }).Count }

Log "NurseLearn AI — recréation ciblée de clamd — $(Get-Date -Format o)$(if ($DryRun) { ' (contrôles seuls)' })"
Log "Sauvegarde : $bk (hors Git)"

# -----------------------------------------------------------------------------
# AVANT
# -----------------------------------------------------------------------------
Log ""; Log ">>> Avant l'intervention"
$cid = (docker compose --profile media ps -q clamd 2>$null | Out-String).Trim()
Result "conteneur_clamd_identifie" ([bool]$cid) $cid
# 1. Journaux encore lisibles (tels quels, non masqués : fichiers locaux hors Git, comme les sauvegardes D14).
docker compose --profile media logs --no-color --timestamps clamd > (Join-Path $bk "journal-docker-lecture-complete.txt") 2> (Join-Path $bk "journal-docker-lecture-complete.erreurs.txt")
docker compose --profile media logs --no-color --timestamps --tail 5000 clamd > (Join-Path $bk "journal-docker-5000-dernieres-lignes.txt") 2>$null
docker cp "${cid}:/var/log/clamav/clamd.log" (Join-Path $bk "clamd.log") 2>&1 | Out-Null
docker cp "${cid}:/var/log/clamav/freshclam.log" (Join-Path $bk "freshclam-dans-clamd.log") 2>&1 | Out-Null
$full = Get-Content (Join-Path $bk "journal-docker-lecture-complete.txt") -Raw -ErrorAction SilentlyContinue
$errs = Get-Content (Join-Path $bk "journal-docker-lecture-complete.erreurs.txt") -Raw -ErrorAction SilentlyContinue
$fileLog = Get-Content (Join-Path $bk "clamd.log") -Raw -ErrorAction SilentlyContinue
$fullN = @($full -split "`n" | Where-Object { $_ }).Count
$fileN = @($fileLog -split "`n" | Where-Object { $_ }).Count
Log "    journal Docker, lecture complète : $fullN lignes$(if ($errs) { ' ; erreur de lecture : ' + $errs.Trim() })"
Log "    journal propre de clamd (/var/log/clamav/clamd.log) : $fileN lignes"
Result "journaux_sauvegardes" ($fileN -gt 0 -and (Test-Path (Join-Path $bk "journal-docker-5000-dernieres-lignes.txt"))) "fichiers=$(@(Get-ChildItem $bk -File).Count)"
# 2. Volumes montés et configuration.
$mounts = (docker inspect -f '{{range .Mounts}}{{.Type}}:{{.Name}}{{.Source}}->{{.Destination}} {{end}}' $cid 2>$null | Out-String).Trim()
docker inspect $cid > (Join-Path $bk "inspect-avant.json") 2>$null
Log "    montages : $mounts"
Result "volumes_montes_identifies" ($mounts -match 'clamav-db' -and $mounts -match 'clamav-sock' -and $mounts -match 'clamd\.conf') ""
docker compose --profile media config clamd > (Join-Path $bk "configuration-compose-clamd.yml") 2>$null
Result "configuration_valide" ($LASTEXITCODE -eq 0) ""
$volsBefore = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" } | Sort-Object)
# 3. Signatures présentes.
$sigs = Dc freshclam @('sh', '-c', 'ls -l /var/lib/clamav/*.cvd /var/lib/clamav/*.cld 2>/dev/null')
$diskBefore = DiskVer
Log "    signatures (volume clamav-db) : $($sigs.Out -replace "`n", ' | ')"
Result "signatures_presentes" ($sigs.Out -match 'main\.c[lv]d' -and $sigs.Out -match 'daily\.c[lv]d' -and $sigs.Out -match 'bytecode\.c[lv]d') "daily=$diskBefore"
# 4. Aucune analyse en cours.
$scanning = Psql "SELECT count(*) FROM media_assets WHERE state = 'scanning'"
Result "aucune_analyse_en_cours" ($scanning -eq "0") "médias en cours d'analyse = $scanning"
Log "    commande prévue : docker compose --profile media up -d --no-deps --force-recreate clamd"

$pre = @($results.Keys | Where-Object { -not $results[$_] })
if ($pre.Count) { Log "ARRÊT : conditions préalables non réunies ($($pre -join ', ')). Aucune intervention."; exit 1 }
if ($DryRun) { Log "Contrôles seuls (-DryRun) : aucune intervention."; exit 0 }
$answer = Read-Host "Recréer le SEUL conteneur clamd (volumes conservés) ? Taper RECREER pour confirmer"
if ($answer -cne "RECREER") { Log "Annulé par l'utilisateur : aucune intervention."; exit 1 }

# -----------------------------------------------------------------------------
# INTERVENTION (une seule commande)
# -----------------------------------------------------------------------------
Log ""; Log ">>> Intervention"
$up = (docker compose --profile media up -d --no-deps --force-recreate clamd 2>&1 | Out-String).Trim()
Log "    $($up -replace "`r?`n", ' | ')"
Result "recreation_executee" ($LASTEXITCODE -eq 0) ""

# -----------------------------------------------------------------------------
# APRÈS
# -----------------------------------------------------------------------------
Log ""; Log ">>> Après l'intervention"
$cid2 = ""; $h = ""
for ($i = 0; $i -lt 180; $i++) {
    $cid2 = (docker compose --profile media ps -q clamd 2>$null | Out-String).Trim()
    $h = if ($cid2) { (docker inspect -f "{{.State.Health.Status}}" $cid2 2>$null | Out-String).Trim() } else { "" }
    if ($h -eq "healthy") { break }
    Start-Sleep -Seconds 10
}
Result "clamd_demarre_nouveau_conteneur" ($cid2 -and $cid2 -ne $cid) "$cid -> $cid2"
Result "clamd_healthy" ($h -eq "healthy") $h
$sigs2 = Dc freshclam @('sh', '-c', 'ls -l /var/lib/clamav/*.cvd /var/lib/clamav/*.cld 2>/dev/null')
$disk2 = DiskVer
Result "signatures_toujours_presentes" ($sigs2.Out -match 'daily\.c[lv]d' -and $disk2 -eq $diskBefore) "daily=$disk2"
$sc = SelfCheck
Result "version_chargee_egale_disque" ($sc -and "$($sc.signature_version)" -eq "$disk2") "chargée=$(if ($sc) { $sc.signature_version }) disque=$disk2 ; âge $(if ($sc) { $sc.signature_age_hours }) h ; fraîches=$(if ($sc) { $sc.signatures_fresh })"
$ping = Dc freshclam @('clamdscan', '--config-file=/etc/clamav/clamd.conf', '--ping', '5') 'clamav'
Result "socket_operationnel" ($ping.Code -eq 0) "ping depuis freshclam=$($ping.Code)"
# Notification FreshClam : le même canal (socket partagé, utilisateur clamav) que NotifyClamd ; un
# rechargement doit être effectivement constaté dans le journal de clamd.
$before = Reloads
$rl = Dc freshclam @('clamdscan', '--config-file=/etc/clamav/clamd.conf', '--reload') 'clamav'
$after = $before
for ($i = 0; $i -lt 60; $i++) { $after = Reloads; if ($after -gt $before) { break }; Start-Sleep -Seconds 5 }
Result "notification_freshclam_rechargement_effectif" ($rl.Code -eq 0 -and $before -ge 0 -and $after -gt $before) "rechargements $before -> $after"
$wst = (docker compose --profile media ps --format '{{.Service}}={{.State}}/{{.Health}}' media-worker 2>&1 | Out-String).Trim()
Result "worker_operationnel" ($wst -match 'media-worker=running/healthy' -and $sc -and $sc.identity) "$wst"
# Lisibilité du nouveau journal Docker : lecture complète sans erreur, cohérente avec la lecture par la fin.
$newFull = (docker compose --profile media logs --no-color clamd 2>&1 | Out-String)
$newTail = (docker compose --profile media logs --no-color --tail 100000 clamd 2>&1 | Out-String)
$nf = @($newFull -split "`n" | Where-Object { $_.Trim() }).Count; $nt = @($newTail -split "`n" | Where-Object { $_.Trim() }).Count
$dockerReloads = @($newFull -split "`n" | Where-Object { $_ -match 'Database correctly reloaded' }).Count
Result "nouveau_journal_entierement_lisible" ($nf -gt 0 -and $nf -eq $nt -and $newFull -notmatch 'error from daemon|Error grabbing logs' -and $dockerReloads -ge 1) "lignes : lecture complète=$nf, par la fin=$nt ; rechargements visibles=$dockerReloads"
# Absence de secrets dans les journaux ACCESSIBLES (nouveau journal Docker complet, sauvegardes lisibles).
$fc = (docker compose --profile media logs --no-color freshclam 2>&1 | Out-String)
$leak = (LeakCount $newFull) + (LeakCount $fc) + (LeakCount "$full") + (LeakCount "$fileLog")
Result "aucun_secret_dans_les_journaux_accessibles" ($leak -eq 0) "secrets retrouvés = $leak (nouveau journal clamd, journal freshclam, sauvegardes lisibles)"
$volsAfter = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" } | Sort-Object)
Result "aucun_volume_modifie" (($volsBefore -join ',') -eq ($volsAfter -join ',')) ($volsAfter -join ', ')
Log ""
Log "Limite : la partie de l'ancien journal Docker postérieure à l'entrée tronquée n'a JAMAIS pu être lue ;"
Log "elle n'est pas auditée. Seuls ont été audités : la lecture complète possible ($fullN lignes), les 5000"
Log "dernières lignes, et le journal propre de clamd ($fileN lignes), sauvegardés dans $bk."

Log ""; Log "================ SYNTHÈSE ================"
foreach ($k in $results.Keys) { Log ("{0,-48} {1}" -f $k, $(if ($results[$k]) { "PASS" } else { "FAIL" })) }
$fails = @($results.Keys | Where-Object { -not $results[$_] })
Log "Total : $($results.Count) contrôles, $($fails.Count) échec(s) — journal $log"
exit $(if ($fails.Count) { 1 } else { 0 })
