# One-click launcher for every AI backend service (desktop-shortcut target).
# Manual fallback for when the boot tasks from register-startup-tasks.ps1 don't fire.
#
# Starts, in order, only what isn't already running (checked by listening port):
#   1. InstantMesh (inside WSL)            :43839
#   2. WSL portproxy sync (needs admin - WSL's IP changes every reboot)
#   3. moderation-service                   :8790
#   4. Fooocus-API                          :8888
#   5. instantmesh-proxy (Cloudflare Tunnel target) :8787
# Each service gets its own titled console window so its logs stay visible; closing a
# window stops that service. Re-running this is safe - running services are skipped.

# Self-elevate: the portproxy sync needs admin.
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    return
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$Host.UI.RawUI.WindowTitle = "PATHS - AI services launcher"

function Test-Port($port) {
    [bool](Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue)
}

function Start-ServiceWindow($title, $port, $workDir, $command) {
    if (Test-Port $port) {
        Write-Host "  [skip] $title already running on :$port" -ForegroundColor DarkGray
        return
    }
    $inner = "`$Host.UI.RawUI.WindowTitle = '$title'; Set-Location '$workDir'; $command"
    Start-Process powershell.exe -WorkingDirectory $workDir -ArgumentList "-NoExit", "-NoProfile", "-Command", $inner
    Write-Host "  [start] $title (:$port)" -ForegroundColor Green
}

Write-Host "Starting PATHS AI services..." -ForegroundColor Cyan

# 1. InstantMesh (WSL)
Start-ServiceWindow "InstantMesh" 43839 $repoRoot `
    "wsl.exe -d Ubuntu -u abhi -- bash -lc '/mnt/c/Users/abhim/Documents/Projects/akaar/InstantMesh/start_instantmesh.sh'"

# 2. Portproxy sync (waits for WSL's IP, re-points the 43839 rules at it)
Write-Host "  [sync] WSL portproxy..." -ForegroundColor Cyan
& "$PSScriptRoot\sync-wsl-portproxy.ps1"

# 3-5. The rest
Start-ServiceWindow "moderation-service" 8790 "$repoRoot\moderation-service" `
    "& '.\venv\Scripts\python.exe' -m uvicorn main:app --host 127.0.0.1 --port 8790"

Start-ServiceWindow "Fooocus-API" 8888 "$repoRoot\Fooocus-API" `
    "& '$repoRoot\Fooocus\venv\Scripts\python.exe' main.py --skip-pip --host 0.0.0.0 --port 8888 --base-url http://10.231.121.101:8888"

Start-ServiceWindow "instantmesh-proxy" 8787 "$repoRoot\instantmesh-proxy" `
    "& 'C:\Program Files\nodejs\node.exe' server.js"

# Models take a while to load - wait up to 3 min for every port to come up, then report.
Write-Host ""
Write-Host "Waiting for services to come up (Fooocus/CLIP model loading can take a minute or two)..." -ForegroundColor Cyan
$ports = [ordered]@{ "InstantMesh" = 43839; "moderation-service" = 8790; "Fooocus-API" = 8888; "instantmesh-proxy" = 8787 }
$deadline = (Get-Date).AddMinutes(3)
do {
    $down = @($ports.Keys | Where-Object { -not (Test-Port $ports[$_]) })
    if ($down.Count -eq 0) { break }
    Start-Sleep -Seconds 5
} while ((Get-Date) -lt $deadline)

Write-Host ""
foreach ($name in $ports.Keys) {
    if (Test-Port $ports[$name]) { Write-Host ("  UP    {0,-20} :{1}" -f $name, $ports[$name]) -ForegroundColor Green }
    else { Write-Host ("  DOWN  {0,-20} :{1}  (check its window for errors)" -f $name, $ports[$name]) -ForegroundColor Red }
}
Write-Host ""
Write-Host "Leave the service windows open. Press Enter to close this launcher." -ForegroundColor Yellow
Read-Host | Out-Null
