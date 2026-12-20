# Stops the AI services started by start-ai-services.ps1 (they run hidden, so there's no
# window to close). Leaves InstantMesh (WSL) alone - it has its own startup task and other
# things on this box may use it.
# -NoPause: don't wait for Enter at the end (used by ai-services-panel.ps1).

param([switch]$NoPause)

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $extra = if ($NoPause) { " -NoPause" } else { "" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"$extra"
    return
}

$ports = [ordered]@{ "instantmesh-proxy" = 8787; "fooocus-api" = 8888; "fooocus-ui" = 7865; "old moderation-service" = 8790 }
foreach ($name in $ports.Keys) {
    $pids = @(Get-NetTCPConnection -State Listen -LocalPort $ports[$name] -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty OwningProcess -Unique)
    if ($pids.Count -eq 0) { Write-Host "  [skip] $name not running" -ForegroundColor DarkGray; continue }
    foreach ($p in $pids) { Stop-Process -Id $p -Force -ErrorAction SilentlyContinue }
    Write-Host "  [stop] $name" -ForegroundColor Green
}
Write-Host "Done."
if (-not $NoPause) { Read-Host "Press Enter to close" | Out-Null }
