# =============================================================================
# NurseLearn AI — Contrôle préalable au passage de validation 2.2.4 (LECTURE SEULE)
# Usage (PowerShell, racine du dépôt C:\NurseLearnAI-git) :
#   powershell -ExecutionPolicy Bypass -File .\scripts\preflight-phase2.2.4.ps1
#
# Ne modifie RIEN : aucun téléchargement forcé de signatures (une seule requête DNS de version publiée),
# aucun rechargement, aucun redémarrage, aucune écriture en base ou dans le stockage, aucun processus
# arrêté. Code de sortie 0 seulement si TOUTES les conditions sont réunies ; sinon 1, avec le blocage.
#
# 1. état du projet : branche, commit, copie propre, verrous Git, absence de push, migrations
#    historiques intactes, volumes, inventaires PostgreSQL et RustFS, publication médicale, pilote PAB ;
# 2. diagnostic ClamAV : moteur, signatures sur disque / chargées par clamd / publiées officiellement,
#    date de publication et âge, dernière mise à jour FreshClam, socket de notification, clamd, worker ;
#    classement de la cause (absence de publication, réseau, FreshClam, notification, rechargement,
#    incompatibilité) ;
# 3. mémoire : disponible, mémoire engagée / limite, fichier d'échange, WSL2 (vmmem), conteneurs, ClamAV,
#    Node.js, Chrome, Playwright, validations concurrentes ;
# 4. services : PostgreSQL, Redis, RustFS, Mailpit, API, Web, media-delivery (santé réelle).
#
# Politique de fraîcheur EXISTANTE, non modifiée : signatures de moins de 48 h pour le worker
# (MEDIA_SIGNATURE_MAX_AGE_HOURS, plafonnée à 48) et de moins de 47 h pour les tests ClamAV réels.
# Marge de planification : un passage complet dure jusqu'à ~5 h et les tests ClamAV de la 2.2.4 en
# fin de passage exigent encore < 47 h ; le contrôle préalable exige donc âge + 5 h < 47 h.
# Journal : docs\validation-logs\preflight-2.2.4-<date>.log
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
$log = Join-Path $logDir "preflight-2.2.4-$stamp.log"
$results = [ordered]@{}
$secrets = @()
$TEST_MAX_AGE_H = 47      # tests ClamAV réels (services/api/tests/api/test_media_scan.py)
$RUN_MARGIN_H = 5         # durée maximale observée d'un passage complet
$MIN_AVAILABLE_GB = 2.0   # mémoire physique disponible (libre + attente) au départ
$MIN_COMMIT_HEADROOM_GB = 4.0  # limite d'engagement − mémoire engagée

function Mask([string]$text) { foreach ($s in $script:secrets) { if ($s -and $s.Length -ge 6) { $text = $text.Replace($s, "***") } }; return $text }
function Log([string]$msg) { $line = Mask $msg; Write-Host $line; Add-Content -Path $script:log -Value $line -Encoding UTF8 }
function Result([string]$name, [bool]$ok, [string]$detail = "") {
    $script:results[$name] = $ok
    $tag = if ($ok) { "PASS" } else { "FAIL" }
    Log "    => [$tag] $name $detail"
}
function Info([string]$msg) { Log "    $msg" }
function Json([string]$raw) { try { return (($raw -split "`r?`n" | Where-Object { $_ -match '^\s*\{' } | Select-Object -Last 1) | ConvertFrom-Json) } catch { return $null } }
function Http([string]$url) {
    try { $r = Invoke-WebRequest -UseBasicParsing -Uri $url -TimeoutSec 15 -ErrorAction Stop; return [int]$r.StatusCode }
    catch { if ($_.Exception.Response) { return [int]$_.Exception.Response.StatusCode } else { return -1 } }
}
$envVars = @{}
Get-Content "$root\.env" | Where-Object { $_ -match '^\s*[A-Z0-9_]+=' } | ForEach-Object { $k, $v = $_ -split '=', 2; $envVars[$k.Trim()] = $v.Trim() }
foreach ($k in $envVars.Keys) { if ($k -match 'PASSWORD|SECRET|SIGNING|TOKEN|API_KEY' -and $envVars[$k]) { $script:secrets += $envVars[$k] } }
$PGU = if ($envVars['POSTGRES_USER']) { $envVars['POSTGRES_USER'] } else { "nurselearn" }
$PGDB = if ($envVars['POSTGRES_DB']) { $envVars['POSTGRES_DB'] } else { "nurselearn" }
$apiPort = if ($envVars['API_PORT']) { $envVars['API_PORT'] } else { "28000" }
$webPort = if ($envVars['WEB_PORT']) { $envVars['WEB_PORT'] } else { "3000" }
$mdPort = if ($envVars['MEDIA_DELIVERY_PORT']) { $envVars['MEDIA_DELIVERY_PORT'] } else { "28001" }
function Psql([string]$sql) { (docker compose exec -T postgres psql -U $PGU -d $PGDB -X -q -At -c $sql 2>&1 | ForEach-Object { "$_" }) -join " " }
function Dc([string]$svc, [string[]]$cmd, [string]$user = "") {
    $a = @('compose', '--profile', 'media', 'exec', '-T') + $(if ($user) { @('-u', $user) } else { @() }) + @($svc) + $cmd
    $out = (& docker @a 2>&1 | ForEach-Object { "$_" }) -join "`n"
    return @{ Code = $LASTEXITCODE; Out = $out.Trim() }
}

Log "NurseLearn AI — contrôle préalable 2.2.4 (lecture seule) — $(Get-Date -Format o)"

# -----------------------------------------------------------------------------
# 1. État du projet
# -----------------------------------------------------------------------------
Log ""; Log ">>> 1. État du projet"
$branch = (git branch --show-current 2>$null)
$head = (git rev-parse --short HEAD 2>$null)
# Étape ultérieure (2.2.5+) : le contrôle préalable est relancé par le script de validation de cette étape.
Result "branche_active" ($branch -eq "phase-2.2.4-enrollment-learning-journey" -or $branch -match '^phase-2\.(2\.[5-9]|3\.1-)') "$branch @ $head"
$dirty = (git status --porcelain 2>$null) -join " "
Result "copie_de_travail_propre" ([string]::IsNullOrWhiteSpace($dirty)) $dirty
$locks = @(Get-ChildItem -Path "$root\.git" -Recurse -Filter "*.lock" -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName.Substring($root.Length + 1) })
Result "aucun_verrou_git" ($locks.Count -eq 0) ($locks -join " ")
$remote = (git ls-remote --heads origin $branch 2>&1 | Out-String).Trim()
Result "branche_non_poussee" ($LASTEXITCODE -eq 0 -and [string]::IsNullOrWhiteSpace($remote)) $(if ($remote) { $remote } else { "absente de origin" })
$hist = (git diff --diff-filter=MD --name-only origin/main...HEAD -- database/schema services/api/alembic/versions 2>$null) -join " "
Result "migrations_historiques_intactes" ([string]::IsNullOrWhiteSpace($hist)) $hist
$vols = @(docker volume ls --format "{{.Name}}" 2>$null | Where-Object { $_ -like "nurselearn*" } | Sort-Object)
$expectedVols = @("nurselearn_clamav-db", "nurselearn_clamav-sock", "nurselearn_pgdata", "nurselearn_redisdata", "nurselearn_s3data")
Result "volumes_docker_presents" (@($expectedVols | Where-Object { $vols -notcontains $_ }).Count -eq 0) ($vols -join ", ")
$counts = Psql "SELECT (SELECT count(*) FROM users) || ' ' || (SELECT count(*) FROM programs) || ' ' || (SELECT count(*) FROM program_releases) || ' ' || (SELECT count(*) FROM media_assets) || ' ' || (SELECT count(*) FROM enrollments) || ' ' || (SELECT count(*) FROM learning_events) || ' ' || (SELECT count(*) FROM audit_logs)"
Info "PostgreSQL (users programs program_releases media_assets enrollments learning_events audit_logs) = $counts"
$mediaStates = Psql "SELECT coalesce(string_agg(state || '=' || n, ' ' ORDER BY state), 'aucun') FROM (SELECT state, count(*) n FROM media_assets GROUP BY state) s"
Info "médias par état : $mediaStates"
$inv = Json ((docker compose run --rm --no-deps -T s3-init python -m app.ops.s3_provision --inventory 2>&1 | ForEach-Object { "$_" }) -join "`n")
Result "inventaire_rustfs" ($null -ne $inv -and $inv.ok) "$(if ($inv) { $inv | ConvertTo-Json -Compress })"
$med = Psql "SELECT count(*) FROM programs WHERE is_medical AND status = 'published'"
Result "aucune_publication_medicale" ($med -eq "0") "programmes médicaux publiés = $med"
$pilot = Psql "SELECT status FROM programs WHERE code = 'pab-qc-socle'"
Result "pilote_pab_en_brouillon" ($pilot -eq "draft") $pilot

# -----------------------------------------------------------------------------
# 2. Diagnostic ClamAV (aucun téléchargement forcé, aucun rechargement)
# -----------------------------------------------------------------------------
Log ""; Log ">>> 2. Diagnostic ClamAV"
$st = (docker compose --profile media ps --format '{{.Service}}={{.State}}/{{.Health}}' 2>&1 | Out-String).Trim() -replace "`r?`n", " "
$clamdOk = $st -match '(^|\s)clamd=running/healthy'
$fcOk = $st -match '(^|\s)freshclam=running/healthy'
$workerOk = $st -match '(^|\s)media-worker=running/healthy'
Result "service_clamd_sain" $clamdOk ""
Result "service_freshclam_sain" $fcOk ""
Result "worker_antivirus_sain" $workerOk ""
# Signatures sur disque (sigtool, lecture du fichier) et chargées par clamd (VERSION, via le worker).
$disk = Dc freshclam @('sh', '-c', 'for f in daily.cld daily.cvd; do [ -s /var/lib/clamav/$f ] && sigtool --info /var/lib/clamav/$f && break; done')
$diskVer = (($disk.Out -split "`n") | Where-Object { $_ -match '^Version:' } | ForEach-Object { ($_ -split '\s+')[1] } | Select-Object -First 1)
$diskBuild = (($disk.Out -split "`n") | Where-Object { $_ -match '^Build time:' } | ForEach-Object { ($_ -replace '^Build time:\s*', '') } | Select-Object -First 1)
$sc = Json ((docker compose exec -T media-worker python -m app.workers.media_scan --self-check 2>&1 | ForEach-Object { "$_" }) -join "`n")
$loadedVer = if ($sc) { "$($sc.signature_version)" } else { "" }
$age = if ($sc -and $null -ne $sc.signature_age_hours) { [double]$sc.signature_age_hours } else { $null }
Info "moteur : $(if ($sc) { $sc.engine_version } else { '?' })"
Info "signatures sur disque : daily $diskVer (construites : $diskBuild)"
Info "signatures chargées par clamd : daily $loadedVer ; publiées le $(if ($sc) { $sc.signatures_published_at }) ; âge $age h ; fraîches selon le worker (< 48 h) : $(if ($sc) { $sc.signatures_fresh })"
# Version officiellement publiée : UNE requête DNS (enregistrement TXT current.cvd.clamav.net), sans téléchargement.
$official = $null; $dnsErr = ""
try {
    $txt = (Resolve-DnsName -Name current.cvd.clamav.net -Type TXT -DnsOnly -ErrorAction Stop | Where-Object { $_.Strings } | Select-Object -First 1).Strings -join ""
    $official = ($txt -split ':')[2]
    Info "version officielle publiée (current.cvd.clamav.net) : daily $official ($txt)"
} catch { $dnsErr = $_.Exception.Message; Info "version officielle : requête DNS en échec ($dnsErr)" }
# Dernière mise à jour FreshClam et incompatibilités éventuelles (journal du conteneur, 400 dernières lignes).
$fcLog = (docker compose --profile media logs --no-color --tail 400 freshclam 2>&1 | ForEach-Object { "$_" })
$lastRun = ($fcLog | Where-Object { $_ -match 'ClamAV update process started at' } | Select-Object -Last 1)
$lastUpd = ($fcLog | Where-Object { $_ -match 'daily\.c[lv]d updated' } | Select-Object -Last 1)
# (« f-level: 90 » figure sur chaque ligne normale : seule une alerte explicite d'obsolescence compte.)
$fcErr = @($fcLog | Where-Object { $_ -match 'ERROR|WARNING|Can''t download|cool-down|outdated|OUTDATED' } | Select-Object -Last 3)
Info "dernière tentative FreshClam : $(($lastRun -replace '^.*\|\s*', ''))"
Info "dernière mise à jour effective : $(if ($lastUpd) { $lastUpd -replace '^.*\|\s*', '' } else { 'aucune dans les 400 dernières lignes' })"
if ($fcErr.Count) { foreach ($e in $fcErr) { Info "  FreshClam : $($e -replace '^.*\|\s*', '')" } }
$ping = Dc freshclam @('clamdscan', '--config-file=/etc/clamav/clamd.conf', '--ping', '5') 'clamav'
Result "socket_de_notification_operationnel" ($ping.Code -eq 0) "ping=$($ping.Code)"

# Classement de la cause, du plus local au plus externe.
$cause = "aucune : signatures à jour"
$freshForRun = ($null -ne $age) -and (($age + $RUN_MARGIN_H) -lt $TEST_MAX_AGE_H) -and $sc.signatures_fresh
if (-not $clamdOk -or -not $sc) { $cause = "clamd indisponible ou injoignable par le worker" }
elseif ($fcErr | Where-Object { $_ -match 'outdated|OUTDATED' }) { $cause = "6. incompatibilité de version (moteur / niveau de fonctionnalité)" }
elseif ($diskVer -and $loadedVer -and $diskVer -ne $loadedVer -and $ping.Code -ne 0) { $cause = "4. notification : socket injoignable, clamd n'a pas été prévenu de la mise à jour" }
elseif ($diskVer -and $loadedVer -and $diskVer -ne $loadedVer) { $cause = "5. rechargement : signatures plus récentes sur disque que celles chargées par clamd" }
elseif ($null -eq $official) { $cause = "2. réseau local : version officielle introuvable (DNS) — $dnsErr" }
elseif ("$official" -match '^\d+$' -and "$diskVer" -match '^\d+$' -and [int]$official -gt [int]$diskVer) { $cause = "3. FreshClam : ClamAV publie daily $official, le disque n'a que $diskVer" }
elseif (-not $freshForRun) { $cause = "1. absence de nouvelle publication officielle : daily $official est la dernière publiée (âge $age h)" }
Info "cause : $cause"
Result "signatures_chargees_egales_disque" ($diskVer -and $diskVer -eq $loadedVer) "disque=$diskVer chargée=$loadedVer"
Result "signatures_fraiches_pour_tout_le_passage" $freshForRun "âge=$age h ; exigé : âge + $RUN_MARGIN_H h < $TEST_MAX_AGE_H h (politique existante, inchangée)"

# -----------------------------------------------------------------------------
# 3. Mémoire (mesures seulement ; aucune application fermée)
# -----------------------------------------------------------------------------
Log ""; Log ">>> 3. Mémoire"
$os = Get-CimInstance Win32_OperatingSystem
$mem = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory
$availGB = [math]::Round($mem.AvailableBytes / 1GB, 1)
$commitGB = [math]::Round($mem.CommittedBytes / 1GB, 1); $limitGB = [math]::Round($mem.CommitLimit / 1GB, 1)
$headGB = [math]::Round(($mem.CommitLimit - $mem.CommittedBytes) / 1GB, 1)
Info "physique : $([math]::Round($os.TotalVisibleMemorySize / 1MB, 1)) Go, disponible $availGB Go (libre stricte $([math]::Round($os.FreePhysicalMemory / 1MB, 1)) Go)"
Info "mémoire engagée : $commitGB Go / limite $limitGB Go (marge $headGB Go)"
foreach ($pf in @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)) { Info "fichier d'échange $($pf.Name) : $($pf.AllocatedBaseSize) Mo alloués, $($pf.CurrentUsage) Mo utilisés (pic $($pf.PeakUsage) Mo)" }
function ProcGB([string[]]$names) { [math]::Round((@(Get-Process -Name $names -ErrorAction SilentlyContinue) | Measure-Object WorkingSet64 -Sum).Sum / 1GB, 2) }
Info "WSL2 (vmmem / vmmemWSL) : $(ProcGB @('vmmem', 'vmmemWSL')) Go ; Docker Desktop : $(ProcGB @('Docker Desktop', 'com.docker.backend', 'com.docker.build')) Go"
Info "Node.js : $(ProcGB @('node')) Go ; Chrome : $(ProcGB @('chrome')) Go ; Edge : $(ProcGB @('msedge')) Go ; Playwright : $(ProcGB @('playwright', 'chrome-headless-shell')) Go"
# Plus gros consommateurs (diagnostic seulement : aucune application n'est fermée).
$top = @(Get-Process -ErrorAction SilentlyContinue | Group-Object ProcessName | ForEach-Object { [pscustomobject]@{ Name = $_.Name; GB = [math]::Round(($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1GB, 2); Commit = [math]::Round(($_.Group | Measure-Object PrivateMemorySize64 -Sum).Sum / 1GB, 2) } } | Sort-Object Commit -Descending | Select-Object -First 12)
Info "plus gros consommateurs (mémoire privée engagée / résidente) : $(($top | ForEach-Object { "$($_.Name) $($_.Commit)/$($_.GB) Go" }) -join ' ; ')"
$dstats = (docker stats --no-stream --format '{{.Name}}={{.MemUsage}}' 2>&1 | ForEach-Object { "$_" })
foreach ($l in $dstats) { if ($l -match '^nurselearn') { Info "conteneur $l" } }
# Exclut ce contrôle ET la chaîne de ses processus parents (ex. validate-phase2.2.6a.ps1 qui l'appelle avant de
# commencer) : seul un passage lancé DANS UN AUTRE arbre de processus est une validation concurrente.
$me = $PID
$ancestors = @()
$cursor = $me
for ($i = 0; $i -lt 16 -and $cursor; $i++) {
    $proc = Get-CimInstance Win32_Process -Filter "ProcessId = $cursor" -ErrorAction SilentlyContinue
    if (-not $proc) { break }
    $ancestors += [int]$proc.ProcessId
    $cursor = [int]$proc.ParentProcessId
}
$concurrent = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe'" | Where-Object { [int]$_.ProcessId -notin $ancestors -and $_.CommandLine -match 'validate-(phase|d14|r3)' } | ForEach-Object { "$($_.ProcessId)" })
$e2e = @(Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" | Where-Object { $_.CommandLine -match 'playwright|vitest' } | ForEach-Object { "$($_.ProcessId)" })
$runC = @(docker ps --format '{{.Names}} {{.Image}}' 2>$null | Where-Object { $_ -match 'mcr.microsoft.com/playwright|python:3.12-slim|node:2' })
Result "aucune_validation_concurrente" ($concurrent.Count -eq 0 -and $e2e.Count -eq 0 -and $runC.Count -eq 0) "PowerShell=$($concurrent -join ',') ; Node e2e=$($e2e -join ',') ; conteneurs de test=$($runC -join ' | ')"
Result "memoire_suffisante" ($availGB -ge $MIN_AVAILABLE_GB -and $headGB -ge $MIN_COMMIT_HEADROOM_GB) "disponible=$availGB Go (≥ $MIN_AVAILABLE_GB) ; marge d'engagement=$headGB Go (≥ $MIN_COMMIT_HEADROOM_GB)"

# -----------------------------------------------------------------------------
# 4. Services
# -----------------------------------------------------------------------------
Log ""; Log ">>> 4. Services"
Info "états : $st"
$bad = @(@('postgres', 'redis', 's3', 'mailpit', 'api', 'web', 'media-delivery', 'media-worker', 'clamd', 'freshclam') | Where-Object { $st -notmatch "(^|\s)$_=running/(healthy)?(\s|$)" })
Result "services_docker_sains" ($bad.Count -eq 0) $(if ($bad.Count) { "non sains : $($bad -join ', ')" } else { "10/10" })
Result "postgresql_disponible" ((Psql "SELECT 1") -eq "1") ""
$rp = (docker compose exec -T redis sh -c 'redis-cli -a "$REDIS_PASSWORD" --no-auth-warning ping' 2>&1 | Out-String).Trim()
Result "redis_disponible" ($rp -eq "PONG") $rp
Result "rustfs_disponible" ((Http "http://127.0.0.1:9000/nl-media-clean/") -eq 403) "accès anonyme = 403 attendu"
Result "mailpit_disponible" ((Http "http://127.0.0.1:8025/api/v1/info") -eq 200) ""
Result "api_disponible" ((Http "http://127.0.0.1:$apiPort/ready") -eq 200) "/ready (PostgreSQL et Redis)"
Result "web_disponible" ((Http "http://127.0.0.1:$webPort/fr") -eq 200) ""
Result "media_delivery_disponible" ((Http "http://127.0.0.1:$mdPort/ready") -eq 200) "/ready"

# -----------------------------------------------------------------------------
Log ""; Log "================ SYNTHÈSE DU CONTRÔLE PRÉALABLE ================"
foreach ($k in $results.Keys) { Log ("{0,-48} {1}" -f $k, $(if ($results[$k]) { "PASS" } else { "FAIL" })) }
$fails = @($results.Keys | Where-Object { -not $results[$_] })
Log "Total : $($results.Count) conditions, $($fails.Count) échec(s) — journal $log"
if ($fails.Count) {
    Log "BLOCAGE : ne PAS lancer validate-phase2.2.4.ps1. Conditions non réunies : $($fails -join ', ')"
    exit 1
}
Log "Toutes les conditions sont réunies : .\scripts\validate-phase2.2.4.ps1 peut être lancé."
exit 0
