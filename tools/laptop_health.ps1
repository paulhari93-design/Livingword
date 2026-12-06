# LivingWord - laptop health while big downloads run.
# Every 10 seconds it writes a page and the browser refreshes it: temperature, battery,
# charger, CPU speed, memory, disk space and health, internet, and the audio download.
# It also keeps the PC awake while it is open. Close the window to stop it.
param([int]$Seconds = 10)
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'

Add-Type -Namespace LWH -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
[LWH.Power]::SetThreadExecutionState([uint32]2147483649) | Out-Null   # stay awake (screen may turn off)

# Only one copy at a time (each download .bat starts one).
$mutex = New-Object System.Threading.Mutex($false, 'LivingWordLaptopHealth')
if (-not $mutex.WaitOne(0)) { Write-Host 'The laptop health page is already running.'; exit 0 }

$vgr  = Join-Path $env:USERPROFILE 'Documents\VGR'
$page = Join-Path $env:TEMP 'livingword_health.html'
$sets = @(
  @{ Name = 'English audio'; Dir = Join-Path $vgr 'Audio_English'; List = Join-Path $vgr 'vgr_english_list.csv' },
  @{ Name = 'Tamil audio';   Dir = Join-Path $vgr 'Audio_Tamil';   List = Join-Path $vgr 'vgr_tamil_list.csv' }
)
foreach ($s in $sets) {
  $s.Total = 0
  if (Test-Path $s.List) { $s.Total = @(Import-Csv $s.List | Where-Object { $_.Audio }).Count }
}
$prevBytes = $null; $prevTime = $null; $lastGrow = Get-Date
# Overheating guard: 95 C or more for 3 minutes in a row -> shut down in 2 minutes.
# (Cancel with cancel_shutdown.bat. If it cools below 90 C first, the shutdown is called off.)
$HotLimit = 95; $HotMinutes = 3; $CoolAgain = 90
$hotSince = $null; $shutdownAt = $null
$healthLog = Join-Path $vgr 'health_log.txt'
$started = Get-Date

function Esc([string]$t) { [System.Net.WebUtility]::HtmlEncode($t) }
function Card($title, $value, $note, $level) {
  # level: ok / warn / bad / info
  "<div class='card $level'><div class='t'>$(Esc $title)</div><div class='v'>$(Esc $value)</div><div class='n'>$(Esc $note)</div></div>"
}
function Size([double]$b) {
  if ($b -ge 1GB) { return ('{0:N1} GB' -f ($b / 1GB)) }
  if ($b -ge 1MB) { return ('{0:N0} MB' -f ($b / 1MB)) }
  return ('{0:N0} KB' -f ($b / 1KB))
}

$opened = $false
while ($true) {
  $cards = @(); $alerts = @()

  # --- Temperature (Windows thermal zones; not every laptop reports one) ---
  $temps = @(Get-CimInstance Win32_PerfFormattedData_Counters_ThermalZoneInformation | ForEach-Object {
    if ($_.HighPrecisionTemperature) { $_.HighPrecisionTemperature / 10 - 273.15 } else { $_.Temperature - 273.15 } } |
    Where-Object { $_ -gt 5 -and $_ -lt 130 })
  if ($temps.Count -eq 0) {
    $temps = @(Get-CimInstance -Namespace root/wmi MSAcpi_ThermalZoneTemperature |
      ForEach-Object { $_.CurrentTemperature / 10 - 273.15 } | Where-Object { $_ -gt 5 -and $_ -lt 130 })
  }
  if ($temps.Count -gt 0) {
    $t = [math]::Round(($temps | Measure-Object -Maximum).Maximum)
    $lvl = 'ok'; $note = 'Normal'
    if ($t -ge 90) { $lvl = 'bad'; $note = 'Very hot - check the vents are not blocked'; $alerts += "Temperature $t C" }
    elseif ($t -ge 75) { $lvl = 'warn'; $note = 'Warm - keep the vents clear' }
    $cards += Card 'Temperature' "$t °C" $note $lvl

    # Overheating guard.
    $nowT = Get-Date
    if ($t -ge $HotLimit) { if (-not $hotSince) { $hotSince = $nowT } } else { $hotSince = $null }
    if (-not $shutdownAt -and $hotSince -and ($nowT - $hotSince).TotalMinutes -ge $HotMinutes) {
      $msg = "LivingWord: the laptop has been at $t C (95 C or more) for $HotMinutes minutes. Shutting down in 2 minutes to protect it. Run cancel_shutdown.bat to stop this."
      & shutdown.exe /s /t 120 /c $msg
      $shutdownAt = $nowT.AddMinutes(2)
      "$($nowT.ToString('yyyy-MM-dd HH:mm:ss'))  SHUTDOWN started: $t C for $HotMinutes min (downloads continue when you run the .bat again)" | Add-Content $healthLog
    }
    if ($shutdownAt -and $t -lt $CoolAgain) {
      & shutdown.exe /a
      "$($nowT.ToString('yyyy-MM-dd HH:mm:ss'))  Shutdown called off: cooled to $t C" | Add-Content $healthLog
      $shutdownAt = $null; $hotSince = $null
    }
    if ($hotSince -and -not $shutdownAt) {
      $left = [math]::Max(0, [math]::Ceiling($HotMinutes - ($nowT - $hotSince).TotalMinutes))
      $alerts += "Very hot ($t C) - shuts down if it stays this hot for $left more minute(s)"
    }
  } else {
    $cards += Card 'Temperature' 'Not reported' 'This laptop does not share its temperature with Windows' 'info'
  }

  # --- CPU load and speed (slow speed under load = heat or power saving) ---
  $pi = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'"
  $load = [int]$pi.PercentProcessorTime
  $perf = [int]$pi.PercentProcessorPerformance
  $lvl = 'ok'; $note = if ($perf -gt 0) { "Speed $perf% of normal" } else { '' }
  if ($perf -gt 0 -and $perf -lt 50 -and $load -gt 50) { $lvl = 'warn'; $note = "Slowed down to $perf% (heat or battery saving)" }
  $cards += Card 'Processor' "$load% busy" $note $lvl

  # --- Memory ---
  $os = Get-CimInstance Win32_OperatingSystem
  $usedPct = [math]::Round(100 - 100 * $os.FreePhysicalMemory / $os.TotalVisibleMemorySize)
  $lvl = 'ok'; if ($usedPct -ge 92) { $lvl = 'bad'; $alerts += "Memory $usedPct% used" } elseif ($usedPct -ge 80) { $lvl = 'warn' }
  $cards += Card 'Memory' "$usedPct% used" ('{0:N1} GB in total' -f ($os.TotalVisibleMemorySize / 1MB)) $lvl
  $up = (Get-Date) - $os.LastBootUpTime
  $cards += Card 'On since' ('{0}d {1}h {2}m' -f $up.Days, $up.Hours, $up.Minutes) "Started $($os.LastBootUpTime.ToString('dd MMM HH:mm'))" 'info'

  # --- Battery and charger ---
  $bat = Get-CimInstance Win32_Battery | Select-Object -First 1
  if ($bat) {
    $pct = [int]$bat.EstimatedChargeRemaining
    $plugged = $bat.BatteryStatus -in 2, 6, 7, 8, 9, 11
    if ($plugged) { $lvl = 'ok'; $note = 'Charger connected' }
    else { $lvl = 'bad'; $note = 'ON BATTERY - plug in the charger'; $alerts += 'Charger not connected' }
    if (-not $plugged -and $pct -le 20) { $note = "ON BATTERY and low - plug in now" }
    $cards += Card 'Battery' "$pct%" $note $lvl
    $full = (Get-CimInstance -Namespace root/wmi BatteryFullChargedCapacity | Select-Object -First 1).FullChargedCapacity
    $design = (Get-CimInstance -Namespace root/wmi BatteryStaticData | Select-Object -First 1).DesignedCapacity
    if ($full -and $design) {
      $h = [math]::Round(100 * $full / $design)
      $lvl = 'ok'; $note = 'Holds most of its original charge'
      if ($h -lt 60) { $lvl = 'bad'; $note = 'Worn - consider a new battery' } elseif ($h -lt 80) { $lvl = 'warn'; $note = 'Some wear (normal with age)' }
      $cards += Card 'Battery health' "$h%" $note $lvl
    }
  } else {
    $cards += Card 'Battery' 'None' 'No battery found' 'info'
  }

  # --- Disk space (where the audio is saved) and disk health ---
  $drive = Get-PSDrive -Name ($vgr.Substring(0, 1))
  if ($drive) {
    $free = $drive.Free; $total = $drive.Used + $drive.Free
    $lvl = 'ok'; $note = 'of ' + (Size $total)
    if ($free -lt 5GB) { $lvl = 'bad'; $note = 'Almost full - downloads will fail'; $alerts += 'Disk almost full' }
    elseif ($free -lt 20GB) { $lvl = 'warn'; $note = 'Getting low' }
    $cards += Card "Free space ($($drive.Name):)" (Size $free) $note $lvl
  }
  foreach ($d in @(Get-PhysicalDisk)) {
    $lvl = if ($d.HealthStatus -eq 'Healthy') { 'ok' } else { 'bad' }
    if ($lvl -eq 'bad') { $alerts += "Disk $($d.FriendlyName): $($d.HealthStatus)" }
    $cards += Card 'Disk health' "$($d.HealthStatus)" "$($d.FriendlyName) ($($d.MediaType))" $lvl
  }

  # --- Internet ---
  $online = $false; $ms = $null
  try { $r = (New-Object System.Net.NetworkInformation.Ping).Send('8.8.8.8', 2000); if ($r.Status -eq 'Success') { $online = $true; $ms = $r.RoundtripTime } } catch {}
  if (-not $online) {
    # Some networks block ping: try the website itself.
    try {
      $sw = [Diagnostics.Stopwatch]::StartNew()
      $q = [Net.WebRequest]::Create('https://branham.org'); $q.Method = 'HEAD'; $q.Timeout = 6000
      $q.GetResponse().Close(); $online = $true; $ms = $sw.ElapsedMilliseconds
    } catch {}
  }
  if ($online) { $cards += Card 'Internet' 'Connected' "Reply in $ms ms" 'ok' }
  else { $cards += Card 'Internet' 'NOT connected' 'Downloads will retry - run the .bat again later if needed' 'bad'; $alerts += 'No internet' }

  # --- Downloads ---
  $dl = @(); $allBytes = 0
  foreach ($s in $sets) {
    if (-not (Test-Path $s.Dir)) { continue }
    $files = @(Get-ChildItem $s.Dir -File)
    $done = @($files | Where-Object { $_.Extension -ne '.part' })
    $part = @($files | Where-Object { $_.Extension -eq '.part' }) | Select-Object -First 1
    $bytes = ($files | Measure-Object Length -Sum).Sum; if (-not $bytes) { $bytes = 0 }
    $allBytes += $bytes
    $pct = if ($s.Total) { [math]::Min(100, [math]::Round(100 * $done.Count / $s.Total)) } else { 0 }
    $now = if ($part) { "Now: $($part.BaseName) ($(Size $part.Length))" } else { '' }
    $dl += "<div class='dl'><div class='row'><b>$(Esc $s.Name)</b><span>$($done.Count) of $($s.Total) files &middot; $(Size $bytes)</span></div>" +
           "<div class='bar'><i style='width:$pct%'></i></div><div class='n'>$(Esc $now)</div></div>"
  }
  $t = Get-Date
  $speed = ''
  if ($prevBytes -ne $null -and $allBytes -gt $prevBytes) {
    $speed = (Size (($allBytes - $prevBytes) / ($t - $prevTime).TotalSeconds)) + '/s'
    $lastGrow = $t
  }
  $idle = [math]::Round(($t - $lastGrow).TotalMinutes)
  $dlNote = if ($speed) { "Downloading at $speed" } elseif ($idle -ge 3) { "Nothing new for $idle minutes - finished, or stopped? Check the download window." } else { 'Waiting...' }
  $prevBytes = $allBytes; $prevTime = $t
  if ($dl.Count -eq 0) { $dl = @("<div class='n'>No audio folder yet in $(Esc $vgr)</div>") }

  if ($shutdownAt) {
    $secs = [math]::Max(0, [math]::Round(($shutdownAt - (Get-Date)).TotalSeconds))
    $alerts = @("SHUTTING DOWN in about $secs seconds - too hot. Run cancel_shutdown.bat to stop it.") + $alerts
  }
  $banner = if ($alerts.Count) { "<div class='alert'>&#9888; " + (Esc ($alerts -join '  ·  ')) + "</div>" } else { "<div class='allok'>&#10003; Everything looks fine</div>" }
  $html = @"
<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="refresh" content="$Seconds">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Laptop health</title>
<style>
:root{--bg:#f5f6f8;--card:#fff;--fg:#1d2330;--mut:#667085;--ok:#1f9d55;--warn:#d97706;--bad:#d92d20;--info:#475467;--line:#e4e7ec}
@media (prefers-color-scheme:dark){:root{--bg:#101318;--card:#1a1f27;--fg:#e6e8ec;--mut:#98a2b3;--line:#2a313c}}
body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.4 "Segoe UI",system-ui,sans-serif}
main{max-width:980px;margin:0 auto;padding:20px 16px}
h1{font-size:20px;margin:0 0 4px}.sub{color:var(--mut);font-size:13px;margin-bottom:14px}
.alert,.allok{padding:12px 14px;border-radius:10px;font-weight:600;margin-bottom:16px}
.alert{background:color-mix(in srgb,var(--bad) 15%,var(--card));color:var(--bad)}
.allok{background:color-mix(in srgb,var(--ok) 13%,var(--card));color:var(--ok)}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(200px,1fr));gap:12px}
.card{background:var(--card);border:1px solid var(--line);border-left:5px solid var(--info);border-radius:10px;padding:12px 14px}
.card.ok{border-left-color:var(--ok)}.card.warn{border-left-color:var(--warn)}.card.bad{border-left-color:var(--bad)}
.t{color:var(--mut);font-size:12px;text-transform:uppercase;letter-spacing:.04em}.v{font-size:24px;font-weight:700;margin:2px 0}
.n{color:var(--mut);font-size:13px}.card.bad .v{color:var(--bad)}.card.warn .v{color:var(--warn)}
h2{font-size:16px;margin:22px 0 10px}
.dl{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:12px 14px;margin-bottom:10px}
.row{display:flex;justify-content:space-between;gap:10px;flex-wrap:wrap}.row span{color:var(--mut);font-size:13px}
.bar{height:8px;background:var(--line);border-radius:4px;margin:8px 0 6px;overflow:hidden}.bar i{display:block;height:100%;background:var(--ok)}
</style></head><body><main>
<h1>Laptop health</h1>
<div class="sub">Updated $($t.ToString('HH:mm:ss')) &middot; refreshes every $Seconds s &middot; keeps the PC awake while its window is open</div>
$banner
<div class="grid">$($cards -join "`n")</div>
<h2>Downloads</h2>
$($dl -join "`n")
<div class="n">$(Esc $dlNote)</div>
</main></body></html>
"@
  $tmp = "$page.tmp"
  [IO.File]::WriteAllText($tmp, $html, (New-Object System.Text.UTF8Encoding $false))
  Move-Item $tmp $page -Force
  if (-not $opened) { Start-Process $page; $opened = $true; Write-Host "Laptop health page opened in your browser. Keep this window open (minimise it)." }
  $tempNow = if ($temps.Count) { "  $([math]::Round(($temps | Measure-Object -Maximum).Maximum)) C" } else { '' }
  $line = "  {0}{1}  {2}" -f $t.ToString('HH:mm:ss'), $tempNow, $(if ($alerts.Count) { 'ALERT: ' + ($alerts -join ', ') } else { 'all fine' })
  Write-Host -NoNewline ("`r" + $line.PadRight(110))
  Start-Sleep -Seconds $Seconds
}
