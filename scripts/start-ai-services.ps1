# Starts every AI backend service. Run from the 'PATHS AI Services' panel (ai-services-panel.ps1,
# the desktop-shortcut target) or directly.
# Manual fallback for when the boot tasks from register-startup-tasks.ps1 don't fire.
#
# Starts, in order, only what isn't already answering:
#   1. InstantMesh (inside WSL)            :43839
#   2. WSL portproxy sync (needs admin - WSL's IP changes every reboot)
#   3. Fooocus-API                          :8888
#   4. Fooocus web UI (Gradio)              :7865
#   5. instantmesh-proxy (Cloudflare Tunnel target, includes content moderation) :8787
#   6. Ollama (text generation, qwen3:4b)   :11434 - only if not already running (the Ollama
#      desktop app also starts its own server at login)
# Then prints the LAN / ZeroTier URLs for the two web UIs (InstantMesh UI is served by
# InstantMesh itself on :43839).
#
# Services run HIDDEN, with output in <repo>\logs\<name>.out.log / .err.log. They used to get
# visible console windows, which caused outages: clicking inside a console window pauses the
# program (Windows "QuickEdit"), and closing the window kills the service. Use
# stop-ai-services.ps1 to stop them. Re-running this is safe - healthy services are skipped.
# -NoPause: don't wait for Enter at the end (used by ai-services-panel.ps1).

param([switch]$NoPause)

# Self-elevate: the portproxy sync and the TCP tuning below need admin.
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $extra = if ($NoPause) { " -NoPause" } else { "" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"$extra"
    return
}

. "$PSScriptRoot\ai-services-common.ps1"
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

# Ollama listens on all interfaces itself (user env OLLAMA_HOST=0.0.0.0:11434), so the old
# ZeroTier portproxy rule for 11434 isn't needed - and if it grabs the port first at boot,
# Ollama can't bind. Remove it.
netsh interface portproxy delete v4tov4 listenaddress=10.231.121.101 listenport=11434 2>$null | Out-Null

# Let other devices on the LAN / ZeroTier reach the web UIs + Fooocus-API. LocalSubnet = only
# addresses on the same subnet as one of this box's adapters (campus LAN, ZeroTier network) -
# never the open internet. The proxy (:8787) is not listed: it's reached via the Cloudflare Tunnel.
Remove-NetFirewallRule -DisplayName "PATHS AI UIs" -ErrorAction SilentlyContinue
New-NetFirewallRule -DisplayName "PATHS AI UIs" -Direction Inbound -Protocol TCP `
    -LocalPort 43839,7865,8888,11434 -RemoteAddress LocalSubnet -Action Allow -Profile Any | Out-Null

function Start-Hidden($name, $url, $workDir, $exe, $argList) {
    if (Test-Up $url) {
        Write-Host "  [skip]  $name already running" -ForegroundColor DarkGray
        return
    }
    Start-Process -FilePath $exe -ArgumentList $argList -WorkingDirectory $workDir -WindowStyle Hidden `
        -RedirectStandardOutput "$logDir\$name.out.log" -RedirectStandardError "$logDir\$name.err.log"
    Write-Host "  [start] $name" -ForegroundColor Green
}

$services = $AiServices

Write-Host "Starting PATHS AI services..." -ForegroundColor Cyan

# 1. InstantMesh (WSL)
Start-Hidden "instantmesh" $services["instantmesh"] $repoRoot "wsl.exe" `
    "-d Ubuntu -u abhi -- bash -lc /mnt/c/Users/abhim/Documents/Projects/akaar/ai-models/InstantMesh/start_instantmesh.sh"

# 2. Portproxy sync (waits for WSL's IP, re-points the 43839 rules at it)
Write-Host "  [sync]  WSL portproxy..." -ForegroundColor Cyan
& "$PSScriptRoot\sync-wsl-portproxy.ps1"

# 3-5. The rest
Start-Hidden "fooocus-api" $services["fooocus-api"] "$repoRoot\ai-models\Fooocus-API" `
    "$repoRoot\ai-models\Fooocus\venv\Scripts\python.exe" "main.py --skip-pip --host 0.0.0.0 --port 8888 --base-url http://10.231.121.101:8888"

# Fooocus's own web UI. Separate process from Fooocus-API: both load SDXL, so they compete
# for VRAM with each other and InstantMesh (Fooocus offloads models from VRAM by default).
Start-Hidden "fooocus-ui" $services["fooocus-ui"] "$repoRoot\ai-models\Fooocus" `
    "$repoRoot\ai-models\Fooocus\venv\Scripts\python.exe" "launch.py --listen 0.0.0.0 --port 7865 --disable-in-browser --disable-analytics"

Start-Hidden "instantmesh-proxy" $services["instantmesh-proxy"] "$repoRoot\ai-services\instantmesh-proxy" `
    "C:\Program Files\nodejs\node.exe" "server.js"

# Ollama: limits so a text model can't take over the GPU InstantMesh/Fooocus share - one model
# at a time, one request at a time, 8k context (Ollama's auto context on a 16 GB card is 128k,
# which made qwen3.6 need 13.6 GB), unloaded 2 min after last use. These apply only to a
# server started here; if the Ollama desktop app's server is already up it is skipped.
$env:OLLAMA_MAX_LOADED_MODELS = "1"
$env:OLLAMA_NUM_PARALLEL = "1"
$env:OLLAMA_CONTEXT_LENGTH = "8192"
$env:OLLAMA_KEEP_ALIVE = "2m"
Start-Hidden "ollama" $services["ollama"] $repoRoot `
    "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe" "serve"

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
Get-ServingDetails | ForEach-Object { Write-Host $_ }

Write-Host ""
Write-Host "Services run in the background - you can close this window." -ForegroundColor Yellow
Write-Host "Logs: $logDir   Stop them from the 'PATHS AI Services' panel." -ForegroundColor Yellow
if (-not $NoPause) { Read-Host "Press Enter to close" | Out-Null }
