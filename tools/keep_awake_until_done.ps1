# Keeps the PC awake while publish_books (or audio_to_text) is still running, then lets
# it sleep normally again. The screen may turn off; the work goes on.
Add-Type -Namespace LWK -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
[LWK.Power]::SetThreadExecutionState([uint32]2147483649) | Out-Null   # stay awake
function Busy {
  @(Get-CimInstance Win32_Process -Filter "Name='python.exe' OR Name='pythonw.exe' OR Name='py.exe'" |
    Where-Object { $_.CommandLine -match 'publish_books\.py|audio_to_text\.py|read_along\.py' }).Count -gt 0
}
if (-not (Busy)) { Write-Host "Nothing is running now (publish_books / audio_to_text). Closing."; Start-Sleep 5; exit }
$start = Get-Date
Write-Host "Keeping the PC awake until the publishing is finished. Leave this window open."
while (Busy) {
  $m = [math]::Round(((Get-Date) - $start).TotalMinutes)
  Write-Host -NoNewline "`r  still running... $m min   "
  Start-Sleep -Seconds 30
}
[LWK.Power]::SetThreadExecutionState([uint32]2147483648) | Out-Null   # normal sleep again
Write-Host "`nFinished at $((Get-Date).ToString('HH:mm')). The PC may sleep normally now."
"$((Get-Date).ToString('yyyy-MM-dd HH:mm'))  publishing finished" | Add-Content (Join-Path $env:USERPROFILE 'Documents\VGR\health_log.txt')
