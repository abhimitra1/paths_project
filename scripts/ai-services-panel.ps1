# Windows control panel for the PATHS AI services (desktop-shortcut target).
# - Live status of each service (checked in the background every 15 s)
# - Start / Stop buttons: run start-ai-services.ps1 / stop-ai-services.ps1 hidden and stream
#   their output into the window (same text the console version printed)
# - "Serving details" button reveals the local / LAN / ZeroTier URLs (clickable)
# Self-elevates once at launch: starting the services needs admin (portproxy, firewall).

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden `
        -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
    return
}

# Hide this script's own console window (the shortcut also starts it hidden).
Add-Type -Name Win -Namespace PathsPanel -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
'@
[PathsPanel.Win]::ShowWindow([PathsPanel.Win]::GetConsoleWindow(), 0) | Out-Null

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

. "$PSScriptRoot\ai-services-common.ps1"
$repoRoot = Split-Path -Parent $PSScriptRoot
$logDir = "$repoRoot\logs"
$mono = New-Object System.Drawing.Font("Consolas", 9.5)

# ---------- window ----------
$form = New-Object System.Windows.Forms.Form
$form.Text = "PATHS AI Services"
$form.Size = New-Object System.Drawing.Size(860, 680)
$form.MinimumSize = New-Object System.Drawing.Size(640, 480)
$form.StartPosition = "CenterScreen"
$form.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)

# Status table
$list = New-Object System.Windows.Forms.ListView
$list.View = "Details"; $list.FullRowSelect = $true; $list.HeaderStyle = "Nonclickable"
$list.Dock = "Top"; $list.Height = 140
[void]$list.Columns.Add("Service", 200)
[void]$list.Columns.Add("Port", 80)
[void]$list.Columns.Add("Status", 140)
[void]$list.Columns.Add("Health URL", 360)
foreach ($name in $AiServices.Keys) {
    $item = New-Object System.Windows.Forms.ListViewItem($name)
    [void]$item.SubItems.Add(([uri]$AiServices[$name]).Port.ToString())
    [void]$item.SubItems.Add("checking...")
    [void]$item.SubItems.Add($AiServices[$name])
    $item.ForeColor = [System.Drawing.Color]::Gray
    [void]$list.Items.Add($item)
}

# Buttons
$buttons = New-Object System.Windows.Forms.FlowLayoutPanel
$buttons.Dock = "Top"; $buttons.Height = 44; $buttons.Padding = New-Object System.Windows.Forms.Padding(4, 6, 4, 0)
function New-Button($text, $width = 130) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text; $b.Width = $width; $b.Height = 30
    $buttons.Controls.Add($b); return $b
}
$btnStart   = New-Button "Start services"
$btnStop    = New-Button "Stop services"
$btnRefresh = New-Button "Refresh status"
$btnDetails = New-Button "Show serving details" 170
$btnLogs    = New-Button "Open logs folder"

# Serving details (hidden until the button is pressed)
$details = New-Object System.Windows.Forms.RichTextBox
$details.Dock = "Top"; $details.Height = 230; $details.ReadOnly = $true; $details.Font = $mono
$details.DetectUrls = $true; $details.Visible = $false; $details.WordWrap = $false
$details.BackColor = [System.Drawing.Color]::FromArgb(250, 246, 240)

# Script output
$output = New-Object System.Windows.Forms.RichTextBox
$output.Dock = "Fill"; $output.ReadOnly = $true; $output.Font = $mono; $output.WordWrap = $false
$output.DetectUrls = $true
$output.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 24)
$output.ForeColor = [System.Drawing.Color]::FromArgb(220, 220, 220)

$statusBar = New-Object System.Windows.Forms.StatusStrip
$statusText = New-Object System.Windows.Forms.ToolStripStatusLabel
$statusText.Text = "Ready"
[void]$statusBar.Items.Add($statusText)

# Dock order: last added docks outermost, so add Fill first and the top strip last.
$form.Controls.Add($output)
$form.Controls.Add($statusBar)
$form.Controls.Add($details)
$form.Controls.Add($buttons)
$form.Controls.Add($list)

$openLink = { param($s, $e) Start-Process $e.LinkText }
$details.add_LinkClicked($openLink)
$output.add_LinkClicked($openLink)

function Add-Output($text, $color) {
    $output.SelectionStart = $output.TextLength
    $output.SelectionColor = if ($color) { $color } else { $output.ForeColor }
    $output.AppendText($text)
    $output.ScrollToCaret()
}

# ---------- background status check ----------
# Runs in its own runspace so a slow/hung service can't freeze the window.
$script:check = $null
function Start-StatusCheck {
    if ($script:check) { return }
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($common)
        . $common
        $result = @{}
        foreach ($n in $AiServices.Keys) { $result[$n] = Test-Up $AiServices[$n] 3 }
        $result
    }).AddArgument("$PSScriptRoot\ai-services-common.ps1")
    $script:check = @{ ps = $ps; handle = $ps.BeginInvoke() }
    $statusText.Text = "Checking services..."
}

function Complete-StatusCheck {
    if (-not $script:check -or -not $script:check.handle.IsCompleted) { return }
    try {
        $r = $script:check.ps.EndInvoke($script:check.handle) | Select-Object -Last 1
        foreach ($item in $list.Items) {
            $up = [bool]$r[$item.Text]
            $item.SubItems[2].Text = if ($up) { "UP" } else { "DOWN" }
            $item.ForeColor = if ($up) { [System.Drawing.Color]::ForestGreen } else { [System.Drawing.Color]::Firebrick }
        }
        $upCount = @($list.Items | Where-Object { $_.SubItems[2].Text -eq "UP" }).Count
        $statusText.Text = "{0} of {1} services up - checked {2:HH:mm:ss}" -f $upCount, $list.Items.Count, (Get-Date)
    } catch {
        $statusText.Text = "Status check failed: $($_.Exception.Message)"
    } finally {
        $script:check.ps.Dispose(); $script:check = $null
    }
}

# ---------- running start/stop scripts ----------
$script:job = $null
function Start-ServiceScript($scriptName, $label) {
    if ($script:job) { return }
    $out = Join-Path $env:TEMP "paths-panel-$scriptName.out.log"
    $err = Join-Path $env:TEMP "paths-panel-$scriptName.err.log"
    Remove-Item $out, $err -ErrorAction SilentlyContinue
    $p = Start-Process powershell.exe -WindowStyle Hidden -PassThru `
        -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSScriptRoot\$scriptName`" -NoPause" `
        -RedirectStandardOutput $out -RedirectStandardError $err
    $script:job = @{ proc = $p; out = $out; err = $err; pos = 0L; label = $label }
    $btnStart.Enabled = $false; $btnStop.Enabled = $false
    Add-Output ("`r`n==== {0} ({1:HH:mm:ss}) ====`r`n" -f $label, (Get-Date)) ([System.Drawing.Color]::Cyan)
    $statusText.Text = "$label..."
}

function Read-NewOutput {
    if (-not (Test-Path $script:job.out)) { return }
    $fs = [System.IO.File]::Open($script:job.out, 'Open', 'Read', 'ReadWrite')
    try {
        if ($fs.Length -le $script:job.pos) { return }
        [void]$fs.Seek($script:job.pos, 'Begin')
        $text = (New-Object System.IO.StreamReader($fs)).ReadToEnd()
        $script:job.pos = $fs.Length
    } finally { $fs.Dispose() }
    foreach ($line in ($text -split "(?<=`n)")) {
        if ($line -eq "") { continue }
        $color = if ($line -match '^\s*(UP|\[start\])') { [System.Drawing.Color]::LightGreen }
                 elseif ($line -match '^\s*DOWN') { [System.Drawing.Color]::Salmon }
                 elseif ($line -match '^\s*\[skip\]') { [System.Drawing.Color]::Gray }
                 else { $null }
        Add-Output $line $color
    }
}

function Update-Job {
    if (-not $script:job) { return }
    Read-NewOutput
    if (-not $script:job.proc.HasExited) { return }
    Read-NewOutput
    if ((Test-Path $script:job.err) -and (Get-Item $script:job.err).Length -gt 0) {
        Add-Output ((Get-Content $script:job.err -Raw) + "`r`n") ([System.Drawing.Color]::Salmon)
    }
    Add-Output ("==== {0} finished ====`r`n" -f $script:job.label) ([System.Drawing.Color]::Cyan)
    $script:job = $null
    $btnStart.Enabled = $true; $btnStop.Enabled = $true
    Start-StatusCheck
}

# ---------- wiring ----------
$btnStart.add_Click({ Start-ServiceScript "start-ai-services.ps1" "Starting services" })
$btnStop.add_Click({
    $ok = [System.Windows.Forms.MessageBox]::Show(
        "Stop instantmesh-proxy, Fooocus-API and Fooocus UI?`n(InstantMesh and Ollama are left running.)",
        "Stop services", "OKCancel", "Question")
    if ($ok -eq "OK") { Start-ServiceScript "stop-ai-services.ps1" "Stopping services" }
})
$btnRefresh.add_Click({ Start-StatusCheck })
$btnLogs.add_Click({ New-Item -ItemType Directory -Force $logDir | Out-Null; Start-Process explorer.exe $logDir })
$btnDetails.add_Click({
    if ($details.Visible) {
        $details.Visible = $false; $btnDetails.Text = "Show serving details"
    } else {
        $details.Text = (Get-ServingDetails) -join "`r`n"
        $details.Visible = $true; $btnDetails.Text = "Hide serving details"
    }
})

# Fast timer: stream script output + collect finished status checks.
$fast = New-Object System.Windows.Forms.Timer
$fast.Interval = 400
$fast.add_Tick({ Update-Job; Complete-StatusCheck })
$fast.Start()

# Slow timer: re-check status every 15 s.
$slow = New-Object System.Windows.Forms.Timer
$slow.Interval = 15000
$slow.add_Tick({ Start-StatusCheck })
$slow.Start()

$form.add_Shown({
    Add-Output "PATHS AI services panel. Logs: $logDir`r`n" ([System.Drawing.Color]::Gray)
    Start-StatusCheck
})
$form.add_FormClosing({ $fast.Stop(); $slow.Stop() })

[void]$form.ShowDialog()
