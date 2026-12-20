# Run this ONCE in an ELEVATED PowerShell (Run as Administrator):
#   powershell -ExecutionPolicy Bypass -File "register-startup-tasks.ps1"
#
# Registers Windows Scheduled Tasks so every backend service this app depends on comes back
# up on its own after a reboot - InstantMesh already has its own task
# (InstantMesh/setup_startup_task.ps1, untouched by this script); this covers the rest:
#   1. PATHS Portproxy Sync    - re-points the WSL-IP-dependent netsh portproxy rules at
#                                 whatever WSL's IP actually is this boot (see
#                                 sync-wsl-portproxy.ps1 - that IP changes every reboot).
#                                 Runs elevated (RunLevel Highest); the other two don't
#                                 need to.
#   2. instantmesh-proxy Startup  (content moderation runs inside it - no separate task)
#   3. Fooocus-API Startup
#
# Deliberately NOT included: the frontend (Vite dev server) - that's run on demand, not a
# standing service.
#
# All three are boot-triggered and start in parallel (no explicit dependency ordering) -
# each tolerates its dependencies not being ready yet: instantmesh-proxy's own requests
# just fail transiently (502, not a crash) until InstantMesh/the portproxy sync catch up,
# and the portproxy-sync script itself retries until WSL's network is actually up. Same
# S4U-logon / restart-on-failure pattern as the existing InstantMesh task, so no password
# ever needs to be stored.

# Derived from this script's own location (scripts/ -> repo root) rather than hardcoded, so
# renaming the folder can't silently point every task at a path that doesn't exist.
# $PSScriptRoot is only set when run as a file (-File / .\script.ps1), NOT when the contents
# are pasted into a console - so bail out rather than register tasks against a bad/stale path.
if (-not $PSScriptRoot) {
    Write-Host "Run this as a file, not by pasting it:" -ForegroundColor Red
    Write-Host '  powershell -ExecutionPolicy Bypass -File "<repo>\scripts\register-startup-tasks.ps1"' -ForegroundColor Red
    return
}
$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path "$repoRoot\ai-services\instantmesh-proxy\server.js")) {
    Write-Host "Repo root '$repoRoot' doesn't contain instantmesh-proxy\server.js - aborting." -ForegroundColor Red
    return
}
Write-Host "Repo root: $repoRoot" -ForegroundColor Cyan
$winUser = "Abhi"

$node = "C:\Program Files\nodejs\node.exe"
$proxyDir = "$repoRoot\ai-services\instantmesh-proxy"
$fooocusApiDir = "$repoRoot\ai-models\Fooocus-API"
$fooocusPython = "$repoRoot\ai-models\Fooocus\venv\Scripts\python.exe"
$syncScript = "$repoRoot\scripts\sync-wsl-portproxy.ps1"

# Parameter name verified against this system's actual ScheduledTasks module
# (Get-Command New-ScheduledTaskSettingsSet).Parameters.Keys - it's MultipleInstances, not
# MultipleInstancesPolicy (the first version of this script had the wrong name, which failed
# loudly enough to notice, but see the -ErrorAction Stop / try-catch below too: that failure
# still let Register-ScheduledTask run with a null Settings arg, which ALSO failed, but the
# script printed "Registered" anyway since nothing was checking for errors before that
# Write-Host - fixed here so a real failure can never again print a false success message).
$restartSettings = @{
    ExecutionTimeLimit          = ([TimeSpan]::Zero)
    RestartCount                = 3
    RestartInterval              = (New-TimeSpan -Minutes 1)
    MultipleInstances            = 'IgnoreNew'
    StartWhenAvailable          = $true
    AllowStartIfOnBatteries     = $true
    DontStopIfGoingOnBatteries  = $true
}

function Register-PATHSTask($Name, $Execute, $Argument, $WorkingDirectory, $RunLevel) {
    $actionArgs = @{ Execute = $Execute; Argument = $Argument }
    if ($WorkingDirectory) { $actionArgs.WorkingDirectory = $WorkingDirectory }

    try {
        $action = New-ScheduledTaskAction @actionArgs -ErrorAction Stop
        $trigger = New-ScheduledTaskTrigger -AtStartup -ErrorAction Stop
        $principal = New-ScheduledTaskPrincipal -UserId $winUser -LogonType S4U -RunLevel $RunLevel -ErrorAction Stop
        $settings = New-ScheduledTaskSettingsSet @restartSettings -ErrorAction Stop

        Register-ScheduledTask -TaskName $Name -Action $action -Trigger $trigger `
            -Principal $principal -Settings $settings -Force -ErrorAction Stop `
            -Description "PATHS backend service - registered by scripts/register-startup-tasks.ps1" | Out-Null
    } catch {
        Write-Host "FAILED to register '$Name': $($_.Exception.Message)" -ForegroundColor Red
        return
    }

    # Confirm it actually exists now rather than trusting Register-ScheduledTask's own
    # success - belt and braces after the false-positive above.
    if (Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue) {
        Write-Host "Registered '$Name'" -ForegroundColor Green
    } else {
        Write-Host "FAILED to register '$Name': task not found after registration attempt" -ForegroundColor Red
    }
}

Write-Host "Registering startup tasks..." -ForegroundColor Cyan

# 1. Portproxy sync - needs admin (netsh portproxy).
Register-PATHSTask `
    -Name "PATHS Portproxy Sync" `
    -Execute "powershell.exe" `
    -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$syncScript`"" `
    -RunLevel Highest

# 2. instantmesh-proxy
Register-PATHSTask `
    -Name "instantmesh-proxy Startup" `
    -Execute $node `
    -Argument "server.js" `
    -WorkingDirectory $proxyDir `
    -RunLevel Limited

# Moderation now runs inside instantmesh-proxy - remove the old standalone task if present.
if (Get-ScheduledTask -TaskName "moderation-service Startup" -ErrorAction SilentlyContinue) {
    Unregister-ScheduledTask -TaskName "moderation-service Startup" -Confirm:$false
    Write-Host "Removed old 'moderation-service Startup' task (moderation is now part of instantmesh-proxy)." -ForegroundColor Green
}

# 3. Fooocus-API (launched from Fooocus-API/ as its working directory, using Fooocus's own
# venv - matches how it's actually been run manually all along, confirmed against the live
# process's real command line + cwd, not guessed from AGENTS.md's doc alone, which turned
# out to describe a different cwd than what's actually running)
Register-PATHSTask `
    -Name "Fooocus-API Startup" `
    -Execute $fooocusPython `
    -Argument "main.py --skip-pip --host 0.0.0.0 --port 8888 --base-url http://10.231.121.101:8888" `
    -WorkingDirectory $fooocusApiDir `
    -RunLevel Limited

Write-Host ""
Write-Host "Done. All three tasks will run at next boot. To start them now without rebooting:" -ForegroundColor Yellow
Write-Host '  Start-ScheduledTask -TaskName "PATHS Portproxy Sync"'
Write-Host '  Start-ScheduledTask -TaskName "instantmesh-proxy Startup"'
Write-Host '  Start-ScheduledTask -TaskName "Fooocus-API Startup"'
Write-Host ""
Write-Host "Note: Start-ScheduledTask will fail with 'already running' for any service you" -ForegroundColor Yellow
Write-Host "still have running manually from this session - stop those processes first if you" -ForegroundColor Yellow
Write-Host "want to test the tasks starting them fresh." -ForegroundColor Yellow
