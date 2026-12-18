# One-click launcher for every AI backend service (desktop-shortcut target).
# Manual fallback for when the boot tasks from register-startup-tasks.ps1 don't fire.
#
# Starts, in order, only what isn't already answering:
#   1. InstantMesh (inside WSL)            :43839
#   2. WSL portproxy sync (needs admin - WSL's IP changes every reboot)
#   3. Fooocus-API                          :8888
#   4. instantmesh-proxy (Cloudflare Tunnel target, includes content moderation) :8787
#
# Services run HIDDEN, with output in <repo>\logs\<name>.out.log / .err.log. They used to get
# visible console windows, which caused outages: clicking inside a console window pauses the
# program (Windows "QuickEdit"), and closing the window kills the service. Use
# stop-ai-services.ps1 to stop them. Re-running this is safe - healthy services are skipped.

# Self-elevate: the portproxy sync and the TCP tuning below need admin.
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    return
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$logDir = "$repoRoot\logs"
New-Item -ItemType Directory -Force $logDir | Out-Null
$Host.UI.RawUI.WindowTitle = "PATHS - AI services launcher"
$env:PYTHONUNBUFFERED = "1"   # so Python logs reach the log files immediately

# TCP port headroom. This box runs for weeks and other apps (ChatGPT desktop, ZeroTier UI,
# Windows Delivery Optimization) leave tens of thousands of TIME_WAIT sockets; once the
# default ~16k outgoing ports run out the proxy can't reach any service and the admin page
# shows everything "Offline". Widen the range (takes effect now) and shorten TIME_WAIT
# (takes effect after the next reboot). Both idempotent.
netsh int ipv4 set dynamicport tcp start=10000 num=55535 | Out-Null
Set-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters -Name TcpTimedWaitDelay -Value 30 -Type DWord

# "Up" = answers HTTP at all (any status, incl. 401/404). A listening socket alone isn't
# enough - a paused or wedged process still accepts connections but never replies.
function Test-Up($url) {
    try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 $url | Out-Null; return $true }
    catch { return [bool]$_.Exception.Response }
}

function Start-Hidden($name, $url, $workDir, $exe, $argList) {
    if (Test-Up $url) {
        Write-Host "  [skip]  $name already running" -ForegroundColor DarkGray
        return
    }
    Start-Process -FilePath $exe -ArgumentList $argList -WorkingDirectory $workDir -WindowStyle Hidden `
        -RedirectStandardOutput "$logDir\$name.out.log" -RedirectStandardError "$logDir\$name.err.log"
    Write-Host "  [start] $name" -ForegroundColor Green
}

$services = [ordered]@{
    "instantmesh"        = "http://127.0.0.1:43839/api/health"
    "fooocus-api"        = "http://127.0.0.1:8888/"
    "instantmesh-proxy"  = "http://127.0.0.1:8787/health"
}

Write-Host "Starting PATHS AI services..." -ForegroundColor Cyan

# 1. InstantMesh (WSL)
Start-Hidden "instantmesh" $services["instantmesh"] $repoRoot "wsl.exe" `
    "-d Ubuntu -u abhi -- bash -lc /mnt/c/Users/abhim/Documents/Projects/akaar/InstantMesh/start_instantmesh.sh"

# 2. Portproxy sync (waits for WSL's IP, re-points the 43839 rules at it)
Write-Host "  [sync]  WSL portproxy..." -ForegroundColor Cyan
& "$PSScriptRoot\sync-wsl-portproxy.ps1"

# 3-4. The rest
Start-Hidden "fooocus-api" $services["fooocus-api"] "$repoRoot\Fooocus-API" `
    "$repoRoot\Fooocus\venv\Scripts\python.exe" "main.py --skip-pip --host 0.0.0.0 --port 8888 --base-url http://10.231.121.101:8888"

Start-Hidden "instantmesh-proxy" $services["instantmesh-proxy"] "$repoRoot\instantmesh-proxy" `
    "C:\Program Files\nodejs\node.exe" "server.js"

# Models take a while to load - wait up to 4 min for everything to answer, then report.
Write-Host ""
Write-Host "Waiting for services to answer (Fooocus and the proxy's moderation models can take a couple of minutes to load)..." -ForegroundColor Cyan
$deadline = (Get-Date).AddMinutes(4)
do {
    $down = @($services.Keys | Where-Object { -not (Test-Up $services[$_]) })
    if ($down.Count -eq 0) { break }
    Start-Sleep -Seconds 5
} while ((Get-Date) -lt $deadline)

Write-Host ""
foreach ($name in $services.Keys) {
    if (Test-Up $services[$name]) { Write-Host ("  UP    {0}" -f $name) -ForegroundColor Green }
    else { Write-Host ("  DOWN  {0}  (see {1}\{0}.err.log)" -f $name, $logDir) -ForegroundColor Red }
}
Write-Host ""
Write-Host "Services run in the background - you can close this window." -ForegroundColor Yellow
Write-Host "Logs: $logDir   Stop them with the 'Stop PATHS AI Services' shortcut." -ForegroundColor Yellow
Read-Host "Press Enter to close" | Out-Null
