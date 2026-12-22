# DockIR.ps1 - set up an ESP32 IR blaster that switches your TV's input when you dock.
#
#   .\DockIR.ps1                                     open the setup window
#   .\DockIR.ps1 -Tab Remote                         open on a tab (Setup, Remote, Blaster)
#   .\DockIR.ps1 -FlashFirmware -Port COM4 [-Board "M5Stack AtomS3 Lite"]
#                                                    build + upload the firmware (console)
param(
    [ValidateSet('', 'Setup', 'Remote', 'Blaster')][string]$Tab = '',
    [switch]$FlashFirmware,
    [string]$Port,
    [string]$Board = 'M5Stack AtomS3 Lite'
)

. (Join-Path $PSScriptRoot 'DockIR.Core.ps1')

if ($FlashFirmware) {
    try {
        Install-DockIRFirmware -Port $Port -Board $Board
        Write-Host "`nFirmware installed." -ForegroundColor Green
    } catch {
        Write-Host "`n$($_.Exception.Message)" -ForegroundColor Red
    }
    Read-Host "`nPress Enter to close"
    return
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace DockIR -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);
'@
[void][DockIR.Native]::SetProcessDPIAware()
[void][DockIR.Native]::SetCurrentProcessExplicitAppUserModelID('DockIR.Setup')   # own taskbar button + icon
[System.Windows.Forms.Application]::EnableVisualStyles()

$Green  = [System.Drawing.Color]::FromArgb(22, 128, 61)
$Orange = [System.Drawing.Color]::FromArgb(194, 120, 3)
$Gray   = [System.Drawing.Color]::DimGray

# Remote tab buttons: name -> code category used for auto-fill
$RemoteSlots = [ordered]@{
    'Power on'     = 'Power on'
    'Power off'    = 'Power off'
    'Power toggle' = 'Power'
    'Source'       = 'Input/Source'
    'HDMI 1'       = 'HDMI 1'
    'HDMI 2'       = 'HDMI 2'
    'HDMI 3'       = 'HDMI 3'
}
$ListNames = @{ Dock = 'When docked'; Press = 'Button press'; Hold = 'Button hold' }

# ---------------------------------------------------------------- helpers

function New-Ctl([string]$Type, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$Text = '', $Parent) {
    $c = New-Object "System.Windows.Forms.$Type"
    $c.Location = New-Object System.Drawing.Point $X, $Y
    $c.Size = New-Object System.Drawing.Size $W, $H
    if ($Text) { $c.Text = $Text }
    if ($Parent) { $Parent.Controls.Add($c) }
    $c
}

function New-Note([int]$X, [int]$Y, [int]$W, [int]$H, [string]$Text, $Parent) {
    $l = New-Ctl Label $X $Y $W $H $Text $Parent
    $l.ForeColor = $Gray
    $l
}

function Set-Status([string]$Text) {
    $statusLabel.Text = $Text
    [System.Windows.Forms.Application]::DoEvents()
}

function Invoke-Busy([string]$Message, [scriptblock]$Action, [switch]$Quiet) {
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    Set-Status $Message
    try { & $Action }
    catch {
        Set-Status "Error: $($_.Exception.Message)"
        if (-not $Quiet) { [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'DockIR', 'OK', 'Warning') }
    }
    finally { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

function Get-SelectedPort {
    $i = $cmbPort.SelectedIndex
    if ($i -lt 0) { throw 'Plug in the blaster and pick its port at the top of the window.' }
    $script:PortList[$i]
}

function Get-Firmware {
    $i = $cmbPort.SelectedIndex
    if ($i -ge 0 -and $script:PortList[$i].PSObject.Properties['Firmware']) { $script:PortList[$i].Firmware }
}

# ---------------------------------------------------------------- window

$form = New-Object System.Windows.Forms.Form
$form.SuspendLayout()
$form.AutoScaleDimensions = New-Object System.Drawing.SizeF 96, 96
$form.AutoScaleMode = 'Dpi'
$form.Text = 'DockIR'
$form.ClientSize = New-Object System.Drawing.Size 820, 652
$form.MinimumSize = New-Object System.Drawing.Size 836, 660
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font 'Segoe UI', 9.5
$iconPath = Join-Path $PSScriptRoot 'DockIR.ico'
if (Test-Path $iconPath) { $form.Icon = New-Object System.Drawing.Icon $iconPath }

# --- top bar: which blaster
[void](New-Ctl Label 14 17 55 22 'Blaster:' $form)
$cmbPort = New-Ctl ComboBox 70 13 240 26 '' $form
$cmbPort.DropDownStyle = 'DropDownList'
$btnRefresh = New-Ctl Button 316 12 80 28 'Refresh' $form
$lblDev = New-Ctl Label 406 17 400 22 '' $form
$lblDev.Anchor = 'Top,Left,Right'

$tabs = New-Ctl TabControl 12 50 796 576 '' $form
$tabs.Anchor = 'Top,Bottom,Left,Right'
$tabs.Padding = New-Object System.Drawing.Point 14, 5
function New-Tab([string]$Title) {
    $p = New-Object System.Windows.Forms.TabPage $Title
    $p.UseVisualStyleBackColor = $true
    $p.Size = New-Object System.Drawing.Size 788, 546    # real starting size, so anchors are measured from it
    $tabs.TabPages.Add($p)
    $p
}
$tabSetup   = New-Tab 'Setup'
$tabRemote  = New-Tab 'Remote'
$tabBlaster = New-Tab 'Blaster'

$status = New-Object System.Windows.Forms.StatusStrip
$statusLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
$statusLabel.Spring = $true
$statusLabel.TextAlign = 'MiddleLeft'
[void]$status.Items.Add($statusLabel)
$form.Controls.Add($status)

# ================================================================ Setup tab: 1) find codes

[void](New-Ctl Label 10 15 48 22 'Brand:' $tabSetup)
$cmbBrand = New-Ctl ComboBox 58 11 190 26 '' $tabSetup
$cmbBrand.AutoCompleteMode = 'SuggestAppend'
$cmbBrand.AutoCompleteSource = 'ListItems'
$btnLoad = New-Ctl Button 254 10 100 28 'Load codes' $tabSetup
$btnMore = New-Ctl Button 360 10 80 28 'More...' $tabSetup
$lblShow = New-Ctl Label 520 15 42 22 'Show:' $tabSetup
$cmbShow = New-Ctl ComboBox 564 11 214 26 '' $tabSetup
$cmbShow.DropDownStyle = 'DropDownList'
[void]$cmbShow.Items.AddRange(@('HDMI inputs', 'Inputs and power', 'Everything'))
$cmbShow.SelectedIndex = 0
$lblShow.Anchor = 'Top,Right'; $cmbShow.Anchor = 'Top,Right'

$lvCodes = New-Ctl ListView 10 44 768 150 '' $tabSetup
$lvCodes.Anchor = 'Top,Bottom,Left,Right'
$lvCodes.View = 'Details'
$lvCodes.FullRowSelect = $true
$lvCodes.MultiSelect = $false
$lvCodes.HideSelection = $false
$lvCodes.ShowItemToolTips = $true
foreach ($col in @(@('Function', 100), @('Button name', 220), @('Protocol', 90), @('Code', 170), @('Found in', 160))) {
    [void]$lvCodes.Columns.Add($col[0], $col[1])
}

$btnTest = New-Ctl Button 10 202 80 30 'Test' $tabSetup
$lblAddTo = New-Ctl Label 100 208 100 22 'Add selected to:' $tabSetup
$btnAddDock  = New-Ctl Button 204 202 112 30 'When docked' $tabSetup
$btnAddPress = New-Ctl Button 321 202 112 30 'Button press' $tabSetup
$btnAddHold  = New-Ctl Button 438 202 112 30 'Button hold' $tabSetup
$btnAddRemote = New-Ctl Button 555 202 95 30 'Remote...' $tabSetup
$lblCount = New-Note 655 208 123 22 '' $tabSetup
$lblCount.TextAlign = 'TopRight'
foreach ($c in $btnTest, $lblAddTo, $btnAddDock, $btnAddPress, $btnAddHold, $btnAddRemote, $lblCount) { $c.Anchor = 'Bottom,Left' }
$lblCount.Anchor = 'Bottom,Right'

# ================================================================ Setup tab: 2) what gets sent

$script:Seqs = @{
    Dock  = (New-Object System.Collections.ArrayList)
    Press = (New-Object System.Collections.ArrayList)
    Hold  = (New-Object System.Collections.ArrayList)
}
$script:SeqLists = @{}

function New-SeqEditor($Parent, [string]$Key, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $lst = New-Ctl ListBox $X $Y $W $H '' $Parent
    $lst.HorizontalScrollbar = $true
    $lst.IntegralHeight = $false
    $script:SeqLists[$Key] = $lst
    $bx = $X
    foreach ($spec in @(@('Up', 46), @('Down', 56), @('Remove', 70), @('Test', 54))) {
        $b = New-Ctl Button $bx ($Y + $H + 4) $spec[1] 28 $spec[0] $Parent
        $b.Tag = $Key
        switch ($spec[0]) {
            'Up'     { $b.Add_Click({ Move-SeqItem $this.Tag -1 }) }
            'Down'   { $b.Add_Click({ Move-SeqItem $this.Tag 1 }) }
            'Remove' { $b.Add_Click({ Remove-SeqItem $this.Tag }) }
            'Test'   { $b.Add_Click({ Test-Seq $this.Tag }) }
        }
        $bx += $spec[1] + 4
    }
}

$grpDock = New-Ctl GroupBox 10 240 250 230 'When docked' $tabSetup
New-SeqEditor $grpDock 'Dock' 10 24 230 132
[void](New-Ctl Label 10 198 140 22 'Wait after docking (sec):' $grpDock)
$numDelay = New-Ctl NumericUpDown 172 195 60 26 '' $grpDock
$numDelay.Maximum = 60; $numDelay.Value = 4

$grpBtn = New-Ctl GroupBox 268 240 510 230 'Physical Button Setup' $tabSetup
$grpBtn.Anchor = 'Bottom,Left,Right'
[void](New-Ctl Label 10 22 230 20 'On press:' $grpBtn)
New-SeqEditor $grpBtn 'Press' 10 42 240 114
[void](New-Ctl Label 260 22 240 20 'On hold (1 second):' $grpBtn)
New-SeqEditor $grpBtn 'Hold' 260 42 240 114
$noteBtn = New-Note 10 192 490 34 'Stored on the blaster itself. If "On hold" is empty, a press sends right away; otherwise it sends when you let go.' $grpBtn
$grpDock.Anchor = 'Bottom,Left'

$lblGap = New-Ctl Label 10 484 165 22 'Gap between codes (ms):' $tabSetup
$numGap = New-Ctl NumericUpDown 176 481 75 26 '' $tabSetup
$numGap.Minimum = 100; $numGap.Maximum = 15000; $numGap.Increment = 250; $numGap.Value = 1500
$chkDockOn = New-Ctl CheckBox 270 483 210 24 'Send codes when docked' $tabSetup
$chkDockOn.Checked = $true

$btnSaveApply = New-Ctl Button 600 477 178 34 'Save and apply' $tabSetup
$btnSaveApply.Font = New-Object System.Drawing.Font 'Segoe UI', 9.5, ([System.Drawing.FontStyle]::Bold)
$lblState = New-Ctl Label 10 518 768 20 '' $tabSetup
foreach ($c in $lblGap, $numGap, $chkDockOn, $lblState) { $c.Anchor = 'Bottom,Left' }
$btnSaveApply.Anchor = 'Bottom,Right'

# menus
$menuMore = New-Object System.Windows.Forms.ContextMenuStrip
$miReload = $menuMore.Items.Add('Download this brand again')
$miOpen   = $menuMore.Items.Add('Open a Flipper .ir file...')
$miManual = $menuMore.Items.Add('Enter a code by hand...')
[void]$menuMore.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$miCat = New-Object System.Windows.Forms.ToolStripMenuItem 'Device type'
[void]$menuMore.Items.Add($miCat)
$miShortcut = $menuMore.Items.Add('Put a DockIR shortcut on the desktop')
foreach ($c in Get-IrdbCategories) {
    $mi = New-Object System.Windows.Forms.ToolStripMenuItem ($c -replace '_', ' ')
    $mi.Tag = $c
    [void]$miCat.DropDownItems.Add($mi)
}
$menuRemote = New-Object System.Windows.Forms.ContextMenuStrip
foreach ($slot in $RemoteSlots.Keys) {
    $mi = $menuRemote.Items.Add("Remote: $slot")
    $mi.Tag = $slot
}

# ================================================================ Remote tab

[void](New-Note 10 12 768 40 'Send any of these right now, to check the blaster and codes. To change one, select a code on the Setup tab and click Remote...' $tabRemote)
$script:Remote = @{}
$script:RemoteButtons = @{}
$bigFont = New-Object System.Drawing.Font 'Segoe UI', 11, ([System.Drawing.FontStyle]::Bold)
$i = 0
foreach ($slot in $RemoteSlots.Keys) {
    $col = $i % 4; $row = [Math]::Floor($i / 4)
    $b = New-Ctl Button (10 + 190 * $col) (60 + 110 * $row) 180 98 '' $tabRemote
    $b.Tag = $slot
    $b.Font = $bigFont
    $b.Add_Click({ Send-RemoteSlot $this.Tag })
    $script:RemoteButtons[$slot] = $b
    $i++
}
$btnAutoFill = New-Ctl Button 10 296 230 30 'Fill in from loaded codes' $tabRemote
[void](New-Note 250 302 528 40 'Picks the most common code for each button from the brand loaded on the Setup tab.' $tabRemote)

# ================================================================ Blaster tab

[void](New-Note 10 12 768 40 'One-time setup for the IR blaster. Plug it in, pick its port at the top of the window, and install the DockIR firmware.' $tabBlaster)
[void](New-Ctl Label 10 62 80 22 'Board:' $tabBlaster)
$cmbBoard = New-Ctl ComboBox 95 58 220 26 '' $tabBlaster
$cmbBoard.DropDownStyle = 'DropDownList'
foreach ($b in (Get-DockIRBoardProfiles).Keys) { [void]$cmbBoard.Items.Add($b) }
$btnFlash = New-Ctl Button 325 57 190 30 'Install / update firmware' $tabBlaster
[void](New-Note 95 92 680 22 'The first install downloads Arduino CLI and ESP32 support (a few hundred MB).' $tabBlaster)

[void](New-Ctl Label 10 136 80 22 'IR LED pin:' $tabBlaster)
$numPin = New-Ctl NumericUpDown 95 133 60 26 '' $tabBlaster
$numPin.Maximum = 48
$btnPin = New-Ctl Button 165 131 80 30 'Set' $tabBlaster
[void](New-Note 255 136 520 40 'Built-in LED on the AtomS3 Lite: 4. IR emitter cable on its Grove port: 2.' $tabBlaster)

$btnLed = New-Ctl Button 10 190 145 30 'LED test' $tabBlaster
[void](New-Note 165 195 610 40 'Lights the IR LED for 3 seconds. Look at it through a phone''s front camera; it should glow purple or white.' $tabBlaster)

$form.ResumeLayout($false)

# ---------------------------------------------------------------- state + config

$script:AllSignals = @()
$script:PortList = @()
$script:Brand = ''
$script:Category = 'TVs'
$script:Cfg = Get-DockIRConfig
$script:Dirty = $false

function ConvertTo-Step($Entry) {
    $enc = ConvertTo-IrTimings $Entry.Signal
    $what = if ($Entry.Category -ne 'Other') { "$($Entry.Category): " } else { '' }
    [pscustomobject]@{
        Label     = "$what$($Entry.Name)  [$($Entry.Protocol) $($Entry.Code)]"
        Name      = $Entry.Name
        Frequency = $enc.Frequency
        Timings   = $enc.Timings
    }
}

function Save-State {
    <# Writes config.json from the window's current settings. #>
    $old = $script:Cfg
    $vid = $null
    if ($cmbPort.SelectedIndex -ge 0 -and $script:PortList[$cmbPort.SelectedIndex].VidPid) { $vid = @($script:PortList[$cmbPort.SelectedIndex].VidPid) }
    elseif ($old -and $old.PSObject.Properties['VidPids'] -and $old.VidPids) { $vid = @($old.VidPids) }
    $script:Cfg = [pscustomobject]@{
        Version      = 3
        VidPids      = $vid
        Board        = [string]$cmbBoard.SelectedItem
        Category     = $script:Category
        Brand        = $script:Brand
        DockEnabled  = $chkDockOn.Checked
        DelaySeconds = [int]$numDelay.Value
        GapMs        = [int]$numGap.Value
        Steps        = @($script:Seqs.Dock)
        PressSteps   = @($script:Seqs.Press)
        HoldSteps    = @($script:Seqs.Hold)
        Remote       = [pscustomobject]$script:Remote
    }
    Save-DockIRConfig $script:Cfg
}

function Update-StateLabel {
    if ($script:Dirty) {
        $lblState.Text = 'Changes not saved yet - click Save and apply'
        $lblState.ForeColor = $Orange
        return
    }
    $agent = Get-DockIRAgentState
    $dock = if ($agent -in 'Running', 'Ready') { "docking trigger on ($($script:Seqs.Dock.Count) code(s) after $([int]$numDelay.Value) s)" } else { 'docking trigger off' }
    $lblState.Text = "Saved: $dock; button press $($script:Seqs.Press.Count) code(s), hold $($script:Seqs.Hold.Count) code(s)."
    $lblState.ForeColor = $Green
}

function Set-Dirty { $script:Dirty = $true; Update-StateLabel }

function Update-Seq([string]$Key) {
    $lst = $script:SeqLists[$Key]
    $lst.Items.Clear()
    $n = 1
    foreach ($s in $script:Seqs[$Key]) { [void]$lst.Items.Add(('{0}. {1}' -f $n++, $(if ($s.Name) { $s.Name } else { $s.Label }))) }
}

function Move-SeqItem([string]$Key, [int]$Dir) {
    $lst = $script:SeqLists[$Key]; $seq = $script:Seqs[$Key]
    $i = $lst.SelectedIndex; $j = $i + $Dir
    if ($i -lt 0 -or $j -lt 0 -or $j -ge $seq.Count) { return }
    $s = $seq[$i]; $seq.RemoveAt($i); $seq.Insert($j, $s)
    Update-Seq $Key; $lst.SelectedIndex = $j
    Set-Dirty
}

function Remove-SeqItem([string]$Key) {
    $lst = $script:SeqLists[$Key]
    if ($lst.SelectedIndex -lt 0) { return }
    $script:Seqs[$Key].RemoveAt($lst.SelectedIndex)
    Update-Seq $Key
    Set-Dirty
}

function Test-Seq([string]$Key) {
    Invoke-Busy 'Sending...' {
        $seq = $script:Seqs[$Key]
        if (-not $seq.Count) { throw "'$($ListNames[$Key])' is empty. Select a code above and click '$($ListNames[$Key])'." }
        $r = Send-DockIRSignal -Port (Get-SelectedPort).Port -Signal @($seq) -GapMs ([int]$numGap.Value)
        if ($r -ne 'OK') { throw $r }
        Set-Status "Sent the $($ListNames[$Key]) codes ($($seq.Count))."
    }
}

function Update-RemoteButtons {
    foreach ($slot in $RemoteButtons.Keys) {
        $b = $RemoteButtons[$slot]
        $s = $script:Remote[$slot]
        $b.Text = if ($s) { "$slot`n" + $(if ($s.Name) { $s.Name } else { 'custom' }) } else { "$slot`n(not set)" }
        $b.ForeColor = if ($s) { [System.Drawing.SystemColors]::ControlText } else { $Gray }
    }
}

function Send-RemoteSlot([string]$Slot) {
    $s = $script:Remote[$Slot]
    if (-not $s) {
        Set-Status "$Slot is not set. Select a code on the Setup tab, click Remote... and pick '$Slot'."
        return
    }
    Invoke-Busy "Sending $Slot..." {
        $r = Send-DockIRSignal -Port (Get-SelectedPort).Port -Signal @($s)
        if ($r -ne 'OK') { throw $r }
        Set-Status "Sent $Slot ($($s.Name))."
    }
}

function Set-RemoteFromCodes([switch]$OnlyEmpty) {
    $filled = @()
    foreach ($slot in $RemoteSlots.Keys) {
        if ($OnlyEmpty -and $script:Remote[$slot]) { continue }
        $best = $script:AllSignals | Where-Object Category -eq $RemoteSlots[$slot] | Select-Object -First 1   # list is sorted by popularity
        if (-not $best) { continue }
        try { $script:Remote[$slot] = ConvertTo-Step $best; $filled += $slot } catch {}
    }
    if ($filled.Count) { Update-RemoteButtons; Save-RemoteOnly }
    $filled
}

function Save-RemoteOnly {
    <# Remote buttons are saved right away, without touching unsaved Setup changes. #>
    $c = Get-DockIRConfig
    if (-not $c) { Save-State; return }
    $c | Add-Member -Force -NotePropertyName Remote -NotePropertyValue ([pscustomobject]$script:Remote)
    $c | Add-Member -Force -NotePropertyName Brand -NotePropertyValue $script:Brand
    $c | Add-Member -Force -NotePropertyName Category -NotePropertyValue $script:Category
    Save-DockIRConfig $c
    $script:Cfg = $c
}

# ---------------------------------------------------------------- blaster

function Update-Ports {
    $cmbPort.Items.Clear()
    $ports = @(Get-DockIRPorts)
    $script:PortList = $ports
    foreach ($p in $ports) {
        [void]$cmbPort.Items.Add($(if ($p.Chip) { "$($p.Port) - $($p.Chip)" } else { "$($p.Port) - $($p.Name)" }))
    }
    if (-not $ports.Count) {
        $lblDev.Text = 'Not connected - plug in the blaster and click Refresh'
        $lblDev.ForeColor = $Orange
        return
    }
    $pick = $null
    for ($i = 0; $i -lt $ports.Count; $i++) {
        if (-not $ports[$i].Candidate) { continue }
        Set-Status "Checking $($ports[$i].Port)..."
        $v = Test-DockIRDevice -Port $ports[$i].Port
        if ($v) { $ports[$i] | Add-Member -Force -NotePropertyName Firmware -NotePropertyValue $v; $pick = $i; break }
        if ($null -eq $pick) { $pick = $i }
    }
    if ($null -eq $pick) { $pick = 0 }
    $cmbPort.SelectedIndex = $pick
    Set-Status 'Ready'
}

function Update-DeviceLabel {
    $fw = Get-Firmware
    if ($cmbPort.SelectedIndex -lt 0) { return }
    if ($fw) {
        $lblDev.Text = 'Connected - ' + ($fw -replace 'DOCKIR', 'DockIR firmware')
        $lblDev.ForeColor = $Green
        if (-not (Test-DockIRFirmwareAtLeast $fw '1.1')) {
            $lblDev.Text += ' (update it on the Blaster tab for button hold)'
            $lblDev.ForeColor = $Orange
        }
    } else {
        $lblDev.Text = 'No DockIR firmware - see the Blaster tab'
        $lblDev.ForeColor = $Orange
    }
}

$btnRefresh.Add_Click({ Invoke-Busy 'Looking for the blaster...' { Update-Ports; Update-DeviceLabel } })
$cmbPort.Add_SelectedIndexChanged({ Update-DeviceLabel })
$cmbBoard.Add_SelectedIndexChanged({ $numPin.Value = (Get-DockIRBoardProfiles)[[string]$cmbBoard.SelectedItem].Ir })

$btnFlash.Add_Click({
    Invoke-Busy 'Starting firmware install...' {
        $p = Get-SelectedPort
        $msg = "Build and upload the DockIR firmware to $($p.Port) as '$($cmbBoard.SelectedItem)'?`n`nA console window shows progress. Codes stored on the blaster are kept."
        if ([System.Windows.Forms.MessageBox]::Show($msg, 'DockIR', 'OKCancel', 'Question') -ne 'OK') { return }
        $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-FlashFirmware', '-Port', $p.Port, '-Board', "`"$($cmbBoard.SelectedItem)`"")
        $script:FlashProc = Start-Process powershell.exe -ArgumentList $psArgs -PassThru
        $btnFlash.Enabled = $false
        Set-Status 'Installing firmware - follow the console window...'
        $flashTimer.Start()
    }
})
$flashTimer = New-Object System.Windows.Forms.Timer
$flashTimer.Interval = 1000
$flashTimer.Add_Tick({
    if ($script:FlashProc -and $script:FlashProc.HasExited) {
        $flashTimer.Stop()
        $btnFlash.Enabled = $true
        Start-Sleep -Seconds 2
        Invoke-Busy 'Checking the blaster...' { Update-Ports; Update-DeviceLabel }
    }
})

$btnPin.Add_Click({
    Invoke-Busy 'Setting IR pin...' {
        $r = Invoke-DockIRCommand -Port (Get-SelectedPort).Port -Line "PIN $([int]$numPin.Value)"
        Set-Status "IR LED pin set to GPIO $([int]$numPin.Value): $r"
    }
})
$btnLed.Add_Click({
    Invoke-Busy 'IR LED on for 3 seconds...' {
        $r = Invoke-DockIRCommand -Port (Get-SelectedPort).Port -Line 'LEDTEST' -TimeoutMs 6000
        Set-Status "LED test: $r"
    }
})

# ---------------------------------------------------------------- codes

function Update-CodeList {
    $lvCodes.BeginUpdate()
    $lvCodes.Items.Clear()
    $shown = 0
    foreach ($e in $script:AllSignals) {
        if ($cmbShow.SelectedIndex -eq 0 -and $e.Category -notlike 'HDMI*') { continue }
        if ($cmbShow.SelectedIndex -eq 1 -and $e.Category -eq 'Other') { continue }
        $item = New-Object System.Windows.Forms.ListViewItem $e.Category
        [void]$item.SubItems.Add($e.Name)
        [void]$item.SubItems.Add($e.Protocol)
        [void]$item.SubItems.Add($e.Code)
        $n = $e.Remotes.Count
        [void]$item.SubItems.Add($(if ($n -eq 1) { $e.Remotes[0] } else { "$n remotes" }))
        $item.ToolTipText = ($e.Remotes | Select-Object -First 15) -join "`n"
        $item.Tag = $e
        [void]$lvCodes.Items.Add($item)
        $shown++
    }
    $lvCodes.EndUpdate()
    $total = @($script:AllSignals).Count
    $lblCount.Text = if (-not $total) { '' }
                     elseif (-not $shown -and $cmbShow.SelectedIndex -eq 0) { 'No HDMI codes' }
                     else { "$shown of $total codes" }
    if ($total -and -not $shown -and $cmbShow.SelectedIndex -eq 0) { Set-Status 'This brand has no HDMI codes in the database - try Show: Inputs and power.' }
}

function Import-Codes([string]$Path, [string]$Source) {
    $script:AllSignals = @(Get-IrdbSignals -Path $Path)
    Update-CodeList
    $filled = @(Set-RemoteFromCodes -OnlyEmpty)
    $extra = if ($filled.Count) { " Remote tab filled in: $($filled -join ', ')." } else { '' }
    Set-Status "$Source - $(@($script:AllSignals).Count) codes. Select one and click Test.$extra"
}

function Import-Brands([switch]$Quiet) {
    $cmbBrand.Items.Clear()
    Invoke-Busy "Loading brand list..." -Quiet:$Quiet {
        $brands = @(Get-IrdbBrands -Category $script:Category)
        $cmbBrand.Items.AddRange([object[]]$brands)
        Set-Status "$($brands.Count) $($script:Category -replace '_',' ') brands. Pick yours and click Load codes."
    }
    foreach ($mi in $miCat.DropDownItems) { $mi.Checked = ($mi.Tag -eq $script:Category) }
}

function Get-SelectedCode {
    if (-not $lvCodes.SelectedItems.Count) { throw 'Select a code in the list first.' }
    $lvCodes.SelectedItems[0].Tag
}

function Invoke-LoadBrand([switch]$Refresh) {
    Invoke-Busy 'Loading codes...' {
        $brand = $cmbBrand.Text.Trim()
        if (-not $brand) { throw 'Pick a brand first.' }
        if (-not @($cmbBrand.Items | Where-Object { $_ -eq $brand }).Count) { throw "'$brand' is not in the list. Pick a brand from the drop-down." }
        Set-Status "Loading $brand codes..."
        $dir = Sync-IrdbBrand -Category $script:Category -Brand $brand -Refresh:$Refresh
        $script:Brand = $brand
        Import-Codes $dir $brand
        Save-RemoteOnly
    }
}

function Add-ToList([string]$Key) {
    Invoke-Busy 'Adding...' {
        $e = Get-SelectedCode
        [void]$script:Seqs[$Key].Add((ConvertTo-Step $e))
        Update-Seq $Key
        $script:SeqLists[$Key].SelectedIndex = $script:Seqs[$Key].Count - 1
        Set-Dirty
        Set-Status "Added '$($e.Name)' to $($ListNames[$Key]). Click Save and apply when you're done."
    }
}

$btnLoad.Add_Click({ Invoke-LoadBrand })
$btnMore.Add_Click({ $menuMore.Show($btnMore, (New-Object System.Drawing.Point 0, $btnMore.Height)) })
$btnAddRemote.Add_Click({ $menuRemote.Show($btnAddRemote, (New-Object System.Drawing.Point 0, $btnAddRemote.Height)) })
$miReload.Add_Click({ Invoke-LoadBrand -Refresh })
$miShortcut.Add_Click({ Invoke-Busy 'Adding shortcut...' { [void](New-DockIRShortcut); Set-Status 'DockIR shortcut added to the desktop.' } })
foreach ($mi in $miCat.DropDownItems) {
    $mi.Add_Click({ $script:Category = $this.Tag; $cmbBrand.Text = ''; Import-Brands })
}
foreach ($mi in $menuRemote.Items) {
    $mi.Add_Click({
        $slot = $this.Tag
        Invoke-Busy 'Assigning...' {
            $e = Get-SelectedCode
            $script:Remote[$slot] = ConvertTo-Step $e
            Update-RemoteButtons
            Save-RemoteOnly
            Set-Status "Remote '$slot' now sends '$($e.Name)' (saved)."
        }
    })
}

$btnAddDock.Add_Click({ Add-ToList 'Dock' })
$btnAddPress.Add_Click({ Add-ToList 'Press' })
$btnAddHold.Add_Click({ Add-ToList 'Hold' })

$miOpen.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Flipper IR files (*.ir)|*.ir|All files (*.*)|*.*'
    if ($dlg.ShowDialog() -ne 'OK') { return }
    Invoke-Busy 'Reading file...' {
        $cmbShow.SelectedIndex = 2
        Import-Codes $dlg.FileName ([IO.Path]::GetFileName($dlg.FileName))
    }
})

$miManual.Add_Click({
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.AutoScaleDimensions = New-Object System.Drawing.SizeF 96, 96
    $dlg.AutoScaleMode = 'Dpi'
    $dlg.Text = 'Enter a code'
    $dlg.Icon = $form.Icon
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ClientSize = New-Object System.Drawing.Size 360, 210
    $dlg.Font = $form.Font
    [void](New-Ctl Label 12 16 100 22 'Name:' $dlg)
    $tName = New-Ctl TextBox 115 13 230 26 'HDMI 1' $dlg
    [void](New-Ctl Label 12 50 100 22 'Protocol:' $dlg)
    $cProto = New-Ctl ComboBox 115 47 230 26 '' $dlg
    $cProto.DropDownStyle = 'DropDownList'
    $cProto.Items.AddRange([object[]](Get-IrProtocols)); $cProto.SelectedIndex = 0
    [void](New-Ctl Label 12 84 100 22 'Address (hex):' $dlg)
    $tAddr = New-Ctl TextBox 115 81 230 26 '' $dlg
    [void](New-Ctl Label 12 118 100 22 'Command (hex):' $dlg)
    $tCmd = New-Ctl TextBox 115 115 230 26 '' $dlg
    $ok = New-Ctl Button 180 165 80 30 'Add' $dlg
    $cancel = New-Ctl Button 265 165 80 30 'Cancel' $dlg
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    if ($dlg.ShowDialog($form) -ne 'OK') { return }
    Invoke-Busy 'Adding code...' {
        $entry = New-IrManualEntry -Protocol $cProto.SelectedItem -Address $tAddr.Text -Command $tCmd.Text -Name $tName.Text
        $script:AllSignals = @($entry) + @($script:AllSignals)
        $cmbShow.SelectedIndex = 2
        Update-CodeList
        $lvCodes.Items[0].Selected = $true
        $lvCodes.Select()
        Set-Status "Added '$($entry.Name)' at the top of the list. Click Test to try it."
    }
})

$cmbShow.Add_SelectedIndexChanged({ Update-CodeList })

$btnTest.Add_Click({
    Invoke-Busy 'Sending...' {
        $e = Get-SelectedCode
        $r = Send-DockIRSignal -Port (Get-SelectedPort).Port -Signal @(ConvertTo-Step $e)
        if ($r -ne 'OK') { throw $r }
        Set-Status "Sent '$($e.Name)'. If the TV reacted, add it below with the buttons under the list."
    }
})
$lvCodes.Add_DoubleClick({ $btnTest.PerformClick() })

$numDelay.Add_ValueChanged({ if ($script:Loaded) { Set-Dirty } })
$numGap.Add_ValueChanged({ if ($script:Loaded) { Set-Dirty } })
$chkDockOn.Add_CheckedChanged({ if ($script:Loaded) { Set-Dirty } })

# ---------------------------------------------------------------- save and apply

$btnSaveApply.Add_Click({
    Invoke-Busy 'Saving...' {
        $notes = New-Object System.Collections.Generic.List[string]

        # 1) settings file
        Save-State

        # 2) docking trigger (scheduled task + agent)
        if ($chkDockOn.Checked -and $script:Seqs.Dock.Count) {
            $p = Get-SelectedPort
            if (-not $p.VidPid) { throw 'The selected port is not a USB device, so it cannot be used to detect docking.' }
            Install-DockIRAgent
            $notes.Add("Docking trigger on: $($script:Seqs.Dock.Count) code(s), $([int]$numDelay.Value) s after docking.")
        } else {
            Uninstall-DockIRAgent
            $notes.Add('Docking trigger off.')
        }

        # 3) physical button (stored on the blaster)
        $fw = Get-Firmware
        if (-not $fw) {
            $notes.Add('Button codes NOT written: the blaster is not connected. Plug it in, click Refresh, then Save and apply again.')
        } else {
            $port = (Get-SelectedPort).Port
            $gap = [int]$numGap.Value
            $r = Set-DockIRButton -Port $port -Action Press -Steps @($script:Seqs.Press) -GapMs $gap
            if ($r -ne 'OK') { throw "Blaster replied '$r' while saving the press codes." }
            if (Test-DockIRFirmwareAtLeast $fw '1.1') {
                $r = Set-DockIRButton -Port $port -Action Hold -Steps @($script:Seqs.Hold) -GapMs $gap
                if ($r -ne 'OK') { throw "Blaster replied '$r' while saving the hold codes." }
                $notes.Add("Button: press $($script:Seqs.Press.Count) code(s), hold $($script:Seqs.Hold.Count) code(s), written to the blaster.")
            } else {
                $notes.Add("Button press written to the blaster. Button hold needs firmware 1.1 - update it on the Blaster tab, then Save and apply again.")
            }
        }

        $script:Dirty = $false
        Update-StateLabel
        Set-Status 'Saved and applied.'
        [void][System.Windows.Forms.MessageBox]::Show(($notes -join "`n`n"), 'DockIR - saved', 'OK', 'Information')
    }
})

$form.Add_FormClosing({
    param($sender, $e)
    if ($script:Dirty) {
        $a = [System.Windows.Forms.MessageBox]::Show('You have changes that are not saved. Close anyway?', 'DockIR', 'YesNo', 'Warning')
        if ($a -ne 'Yes') { $e.Cancel = $true }
    }
})

$btnAutoFill.Add_Click({
    if (-not @($script:AllSignals).Count) { Set-Status 'Load your brand on the Setup tab first.'; return }
    $filled = @(Set-RemoteFromCodes)
    Set-Status $(if ($filled.Count) { "Filled in: $($filled -join ', ')." } else { 'No matching codes in the loaded list.' })
})

# ---------------------------------------------------------------- startup

$form.Add_Shown({
    $cfg = $script:Cfg
    $has = { param($n) $cfg -and $cfg.PSObject.Properties[$n] -and $null -ne $cfg.$n }
    $cmbBoard.SelectedItem = if (& $has 'Board') { $cfg.Board } else { 'M5Stack AtomS3 Lite' }
    if ($cmbBoard.SelectedIndex -lt 0) { $cmbBoard.SelectedIndex = 0 }
    if ($cfg) {
        $numDelay.Value = [Math]::Min(60, [int]$cfg.DelaySeconds)
        $numGap.Value = [Math]::Max(100, [Math]::Min(15000, [int]$cfg.GapMs))
        foreach ($s in @($cfg.Steps | Where-Object { $_ })) { [void]$script:Seqs.Dock.Add($s) }
        $press = if (& $has 'PressSteps') { $cfg.PressSteps } elseif (& $has 'ButtonSteps') { $cfg.ButtonSteps } else { @() }
        foreach ($s in @($press | Where-Object { $_ })) { [void]$script:Seqs.Press.Add($s) }
        if (& $has 'HoldSteps') { foreach ($s in @($cfg.HoldSteps | Where-Object { $_ })) { [void]$script:Seqs.Hold.Add($s) } }
        if (& $has 'Remote') {
            foreach ($p in $cfg.Remote.PSObject.Properties) { if ($RemoteSlots.Contains($p.Name)) { $script:Remote[$p.Name] = $p.Value } }
        }
        if (& $has 'Category') { $script:Category = $cfg.Category }
        if (& $has 'Brand') { $script:Brand = $cfg.Brand }
        $chkDockOn.Checked = if (& $has 'DockEnabled') { [bool]$cfg.DockEnabled } else { (Get-DockIRAgentState) -ne 'Not installed' }
    }
    foreach ($k in 'Dock', 'Press', 'Hold') { Update-Seq $k }
    Update-RemoteButtons
    Invoke-Busy 'Looking for the blaster...' -Quiet { Update-Ports; Update-DeviceLabel }

    Import-Brands -Quiet
    if ($script:Brand) {
        $cmbBrand.Text = $script:Brand
        $dir = Get-IrdbCachedBrandPath -Category $script:Category -Brand $script:Brand
        if ($dir) { Invoke-Busy 'Loading saved codes...' -Quiet { Import-Codes $dir $script:Brand } }
    }
    $script:Loaded = $true
    Update-StateLabel
    try { if (Update-DockIRShortcut) { Set-Status 'A DockIR shortcut was added to your desktop.' } } catch {}   # nice to have, never blocks setup
    if ($Tab) {
        $tabs.SelectedTab = @{ Setup = $tabSetup; Remote = $tabRemote; Blaster = $tabBlaster }[$Tab]
    } elseif (-not (Get-Firmware)) {
        $tabs.SelectedTab = $tabBlaster
    }
})

[void]$form.ShowDialog()
