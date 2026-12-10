# DockIR.ps1 - set up an ESP32 IR blaster that switches your TV's input when you dock.
#
#   .\DockIR.ps1                                     open the setup window
#   .\DockIR.ps1 -FlashFirmware -Port COM4 [-Board "M5Stack AtomS3 Lite"]
#                                                    build + upload the firmware (console)
#   .\DockIR.ps1 -Tab Remote                         open on a tab (Codes, Docked, Button, Remote, Setup)
param(
    [ValidateSet('', 'Codes', 'Docked', 'Button', 'Remote', 'Setup')][string]$Tab = '',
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

# Remote tab slots: name -> code category used for auto-fill
$RemoteSlots = [ordered]@{
    'Power on'     = 'Power on'
    'Power off'    = 'Power off'
    'Power toggle' = 'Power'
    'Source'       = 'Input/Source'
    'HDMI 1'       = 'HDMI 1'
    'HDMI 2'       = 'HDMI 2'
    'HDMI 3'       = 'HDMI 3'
}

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

# ---------------------------------------------------------------- window

$form = New-Object System.Windows.Forms.Form
$form.SuspendLayout()
$form.AutoScaleDimensions = New-Object System.Drawing.SizeF 96, 96
$form.AutoScaleMode = 'Dpi'
$form.Text = 'DockIR'
$form.ClientSize = New-Object System.Drawing.Size 760, 560
$form.MinimumSize = New-Object System.Drawing.Size 700, 520
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font 'Segoe UI', 9.5
$iconPath = Join-Path $PSScriptRoot 'DockIR.ico'
if (Test-Path $iconPath) { $form.Icon = New-Object System.Drawing.Icon $iconPath }

# --- top bar: which blaster
[void](New-Ctl Label 14 17 55 22 'Blaster:' $form)
$cmbPort = New-Ctl ComboBox 70 13 240 26 '' $form
$cmbPort.DropDownStyle = 'DropDownList'
$btnRefresh = New-Ctl Button 316 12 80 28 'Refresh' $form
$lblDev = New-Ctl Label 406 17 340 22 '' $form
$lblDev.Anchor = 'Top,Left,Right'

$tabs = New-Ctl TabControl 12 50 736 482 '' $form
$tabs.Anchor = 'Top,Bottom,Left,Right'
$tabs.Padding = New-Object System.Drawing.Point 14, 5
function New-Tab([string]$Title) {
    $p = New-Object System.Windows.Forms.TabPage $Title
    $p.Padding = New-Object System.Windows.Forms.Padding 8
    $p.UseVisualStyleBackColor = $true
    # give the page its real starting size first, so bottom/right anchors are measured from it
    $p.Size = New-Object System.Drawing.Size 728, 452
    $tabs.TabPages.Add($p)
    $p
}
$tabCodes  = New-Tab 'TV codes'
$tabDock   = New-Tab 'When docked'
$tabButton = New-Tab 'Button'
$tabRemote = New-Tab 'Remote'
$tabSetup  = New-Tab 'Blaster setup'

$status = New-Object System.Windows.Forms.StatusStrip
$statusLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
$statusLabel.Spring = $true
$statusLabel.TextAlign = 'MiddleLeft'
[void]$status.Items.Add($statusLabel)
$form.Controls.Add($status)

# ================================================================ TV codes tab

[void](New-Ctl Label 10 15 50 22 'Brand:' $tabCodes)
$cmbBrand = New-Ctl ComboBox 62 11 200 26 '' $tabCodes
$cmbBrand.AutoCompleteMode = 'SuggestAppend'
$cmbBrand.AutoCompleteSource = 'ListItems'
$btnLoad = New-Ctl Button 268 10 110 28 'Load codes' $tabCodes
$btnMore = New-Ctl Button 384 10 90 28 'More...' $tabCodes

[void](New-Ctl Label 490 15 45 22 'Show:' $tabCodes)
$cmbShow = New-Ctl ComboBox 536 11 180 26 '' $tabCodes
$cmbShow.DropDownStyle = 'DropDownList'
[void]$cmbShow.Items.AddRange(@('HDMI inputs', 'Inputs and power', 'Everything'))
$cmbShow.SelectedIndex = 0
$cmbShow.Anchor = 'Top,Left'

$lvCodes = New-Ctl ListView 10 46 706 318 '' $tabCodes
$lvCodes.Anchor = 'Top,Bottom,Left,Right'
$lvCodes.View = 'Details'
$lvCodes.FullRowSelect = $true
$lvCodes.MultiSelect = $false
$lvCodes.HideSelection = $false
$lvCodes.ShowItemToolTips = $true
foreach ($col in @(@('Function', 95), @('Button name', 215), @('Protocol', 85), @('Code', 160), @('Found in', 130))) {
    [void]$lvCodes.Columns.Add($col[0], $col[1])
}

$btnTest = New-Ctl Button 10 372 100 30 'Test' $tabCodes
$lblUse = New-Ctl Label 124 378 55 22 'Use for:' $tabCodes
$cmbUseFor = New-Ctl ComboBox 180 374 175 26 '' $tabCodes
$cmbUseFor.DropDownStyle = 'DropDownList'
[void]$cmbUseFor.Items.AddRange(@('When docked', 'Blaster button') + @($RemoteSlots.Keys | ForEach-Object { "Remote: $_" }))
$cmbUseFor.SelectedIndex = 0
$btnAssign = New-Ctl Button 361 372 80 30 'Add' $tabCodes
$lblCount = New-Note 452 378 264 22 '' $tabCodes
$lblCount.TextAlign = 'TopRight'
foreach ($c in $btnTest, $lblUse, $cmbUseFor, $btnAssign) { $c.Anchor = 'Bottom,Left' }
$lblCount.Anchor = 'Bottom,Right'
$noteCodes = New-Note 10 410 706 40 'Pick your TV brand and click Load codes. Select a code and click Test (or double-click it) until the TV reacts, then choose where to use it and click Add. Codes found in more remotes are more likely to work.' $tabCodes
$noteCodes.Anchor = 'Bottom,Left,Right'

$menuMore = New-Object System.Windows.Forms.ContextMenuStrip
$miReload = $menuMore.Items.Add('Download this brand again')
$miOpen   = $menuMore.Items.Add('Open a Flipper .ir file...')
$miManual = $menuMore.Items.Add('Enter a code by hand...')
[void]$menuMore.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$miCat = New-Object System.Windows.Forms.ToolStripMenuItem 'Device type'
[void]$menuMore.Items.Add($miCat)
foreach ($c in Get-IrdbCategories) {
    $mi = New-Object System.Windows.Forms.ToolStripMenuItem ($c -replace '_', ' ')
    $mi.Tag = $c
    [void]$miCat.DropDownItems.Add($mi)
}

# ================================================================ sequence editors (When docked + Button)

$script:Seqs = @{ Dock = (New-Object System.Collections.ArrayList); Button = (New-Object System.Collections.ArrayList) }
$script:SeqLists = @{}

function New-SeqEditor($Page, [string]$Key, [int]$Y, [int]$H) {
    $lst = New-Ctl ListBox 10 $Y 580 $H '' $Page
    $lst.Anchor = 'Top,Bottom,Left,Right'
    $lst.HorizontalScrollbar = $true
    $lst.IntegralHeight = $false
    $script:SeqLists[$Key] = $lst
    $i = 0
    foreach ($t in 'Move up', 'Move down', 'Remove', 'Test') {
        $b = New-Ctl Button 600 ($Y + 34 * $i) 116 30 $t $Page
        $b.Anchor = 'Top,Right'
        $b.Tag = $Key
        switch ($t) {
            'Move up'   { $b.Add_Click({ Move-SeqItem $this.Tag -1 }) }
            'Move down' { $b.Add_Click({ Move-SeqItem $this.Tag 1 }) }
            'Remove'    { $b.Add_Click({ Remove-SeqItem $this.Tag }) }
            'Test'      { $b.Add_Click({ Test-Seq $this.Tag }) }
        }
        $i++
    }
}

function Update-Seq([string]$Key) {
    $lst = $script:SeqLists[$Key]
    $lst.Items.Clear()
    $n = 1
    foreach ($s in $script:Seqs[$Key]) { [void]$lst.Items.Add(('{0}.  {1}' -f $n++, $s.Label)) }
}

function Move-SeqItem([string]$Key, [int]$Dir) {
    $lst = $script:SeqLists[$Key]; $seq = $script:Seqs[$Key]
    $i = $lst.SelectedIndex; $j = $i + $Dir
    if ($i -lt 0 -or $j -lt 0 -or $j -ge $seq.Count) { return }
    $s = $seq[$i]; $seq.RemoveAt($i); $seq.Insert($j, $s)
    Update-Seq $Key; $lst.SelectedIndex = $j
    Set-Unsaved $Key
}

function Remove-SeqItem([string]$Key) {
    $lst = $script:SeqLists[$Key]
    if ($lst.SelectedIndex -lt 0) { return }
    $script:Seqs[$Key].RemoveAt($lst.SelectedIndex)
    Update-Seq $Key
    Set-Unsaved $Key
}

function Test-Seq([string]$Key) {
    Invoke-Busy 'Sending...' {
        $seq = $script:Seqs[$Key]
        if (-not $seq.Count) { throw 'The list is empty. Add codes from the TV codes tab.' }
        $gap = if ($Key -eq 'Dock') { [int]$numGap.Value } else { [int]$numBtnGap.Value }
        $r = Send-DockIRSignal -Port (Get-SelectedPort).Port -Signal @($seq) -GapMs $gap
        if ($r -ne 'OK') { throw $r }
        Set-Status "Sent $($seq.Count) code(s)."
    }
}

function Set-Unsaved([string]$Key) {
    if ($Key -eq 'Dock') { $lblDockState.Text = 'Changes not saved yet'; $lblDockState.ForeColor = $Orange }
    else { $lblBtnState.Text = 'Changes not saved to the blaster yet'; $lblBtnState.ForeColor = $Orange }
}

# ================================================================ When docked tab

[void](New-Note 10 12 706 22 'Sent automatically a few seconds after you dock the handheld.' $tabDock)
New-SeqEditor $tabDock 'Dock' 40 270

$lblDelay = New-Ctl Label 10 326 170 22 'Wait after docking (sec):' $tabDock
$numDelay = New-Ctl NumericUpDown 182 323 60 26 '' $tabDock
$numDelay.Maximum = 60; $numDelay.Value = 4
$lblGap = New-Ctl Label 270 326 165 22 'Gap between codes (ms):' $tabDock
$numGap = New-Ctl NumericUpDown 437 323 75 26 '' $tabDock
$numGap.Minimum = 100; $numGap.Maximum = 15000; $numGap.Increment = 250; $numGap.Value = 1500

$btnSave = New-Ctl Button 10 372 170 34 'Save and enable' $tabDock
$btnSave.Font = New-Object System.Drawing.Font 'Segoe UI', 9.5, ([System.Drawing.FontStyle]::Bold)
$btnDisable = New-Ctl Button 186 372 100 34 'Disable' $tabDock
$lblDockState = New-Ctl Label 300 381 416 22 '' $tabDock
foreach ($c in $lblDelay, $numDelay, $lblGap, $numGap, $btnSave, $btnDisable, $lblDockState) { $c.Anchor = 'Bottom,Left' }

# ================================================================ Button tab

[void](New-Note 10 12 706 22 'Sent when you press the button on the blaster. Stored on the blaster itself, so it works even when this PC is not docked.' $tabButton)
New-SeqEditor $tabButton 'Button' 40 270

$lblBtnGap = New-Ctl Label 10 326 165 22 'Gap between codes (ms):' $tabButton
$numBtnGap = New-Ctl NumericUpDown 177 323 75 26 '' $tabButton
$numBtnGap.Minimum = 100; $numBtnGap.Maximum = 15000; $numBtnGap.Increment = 250; $numBtnGap.Value = 1500
$btnCopyDock = New-Ctl Button 270 321 190 30 'Copy from When docked' $tabButton

$btnBtnSave = New-Ctl Button 10 372 170 34 'Save to blaster' $tabButton
$btnBtnSave.Font = $btnSave.Font
$btnBtnClear = New-Ctl Button 186 372 100 34 'Clear' $tabButton
$lblBtnState = New-Ctl Label 300 381 416 22 '' $tabButton
foreach ($c in $lblBtnGap, $numBtnGap, $btnCopyDock, $btnBtnSave, $btnBtnClear, $lblBtnState) { $c.Anchor = 'Bottom,Left' }

# ================================================================ Remote tab

[void](New-Note 10 12 706 40 'Send any of these right now, to check the blaster and codes. To change a code, select it on the TV codes tab and pick "Remote: ..." under Use for.' $tabRemote)
$script:Remote = @{}
$script:RemoteButtons = @{}
$bigFont = New-Object System.Drawing.Font 'Segoe UI', 11, ([System.Drawing.FontStyle]::Bold)
$i = 0
foreach ($slot in $RemoteSlots.Keys) {
    $col = $i % 4; $row = [Math]::Floor($i / 4)
    $b = New-Ctl Button (10 + 176 * $col) (64 + 104 * $row) 166 92 '' $tabRemote
    $b.Tag = $slot
    $b.Font = $bigFont
    $b.Add_Click({ Send-RemoteSlot $this.Tag })
    $script:RemoteButtons[$slot] = $b
    $i++
}
$btnAutoFill = New-Ctl Button 10 290 230 30 'Fill in from loaded codes' $tabRemote
[void](New-Note 250 296 466 40 'Picks the most common code for each button from the brand loaded on the TV codes tab.' $tabRemote)

# ================================================================ Blaster setup tab

[void](New-Note 10 12 706 40 'One-time setup for the IR blaster. Plug it in, pick its port at the top of the window, and install the DockIR firmware.' $tabSetup)
[void](New-Ctl Label 10 62 80 22 'Board:' $tabSetup)
$cmbBoard = New-Ctl ComboBox 95 58 220 26 '' $tabSetup
$cmbBoard.DropDownStyle = 'DropDownList'
foreach ($b in (Get-DockIRBoardProfiles).Keys) { [void]$cmbBoard.Items.Add($b) }
$btnFlash = New-Ctl Button 325 57 190 30 'Install / update firmware' $tabSetup
[void](New-Note 95 92 620 22 'The first install downloads Arduino CLI and ESP32 support (a few hundred MB).' $tabSetup)

[void](New-Ctl Label 10 136 80 22 'IR LED pin:' $tabSetup)
$numPin = New-Ctl NumericUpDown 95 133 60 26 '' $tabSetup
$numPin.Maximum = 48
$btnPin = New-Ctl Button 165 131 80 30 'Set' $tabSetup
[void](New-Note 255 136 460 40 'Built-in LED on the AtomS3 Lite: 4. IR emitter cable on its Grove port: 2.' $tabSetup)

$btnLed = New-Ctl Button 10 190 145 30 'LED test' $tabSetup
[void](New-Note 165 195 550 40 'Lights the IR LED for 3 seconds. Look at it through a phone''s front camera; it should glow purple or white.' $tabSetup)

$form.ResumeLayout($false)

# ---------------------------------------------------------------- state + config

$script:AllSignals = @()
$script:PortList = @()
$script:Brand = ''
$script:Category = 'TVs'
$script:Cfg = Get-DockIRConfig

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
    <# Writes config.json. Dock and button lists are written as last saved, the remote as it is now. #>
    $old = $script:Cfg
    $vid = $null
    if ($cmbPort.SelectedIndex -ge 0 -and $script:PortList[$cmbPort.SelectedIndex].VidPid) { $vid = @($script:PortList[$cmbPort.SelectedIndex].VidPid) }
    elseif ($old -and $old.VidPids) { $vid = @($old.VidPids) }
    $script:Cfg = [pscustomobject]@{
        Version      = 2
        VidPids      = $vid
        Board        = [string]$cmbBoard.SelectedItem
        Category     = $script:Category
        Brand        = $script:Brand
        DelaySeconds = [int]$numDelay.Value
        GapMs        = [int]$numGap.Value
        Steps        = @($script:SavedDock)
        ButtonGapMs  = [int]$numBtnGap.Value
        ButtonSteps  = @($script:SavedButton)
        Remote       = [pscustomobject]$script:Remote
    }
    Save-DockIRConfig $script:Cfg
}

function Update-AgentLabel {
    $state = Get-DockIRAgentState
    if ($state -in 'Running', 'Ready') {
        $lblDockState.Text = "Enabled - runs at logon (agent: $($state.ToLower()))"
        $lblDockState.ForeColor = $Green
    } else {
        $lblDockState.Text = 'Not enabled'
        $lblDockState.ForeColor = $Gray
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
        Set-Status "$Slot is not set. Pick a code on the TV codes tab and choose 'Remote: $Slot' under Use for."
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
    if ($filled.Count) { Update-RemoteButtons; Save-State }
    $filled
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
    $i = $cmbPort.SelectedIndex
    if ($i -lt 0) { return }
    $p = $script:PortList[$i]
    if ($p.PSObject.Properties['Firmware']) {
        $lblDev.Text = 'Connected - ' + ($p.Firmware -replace 'DOCKIR', 'DockIR firmware')
        $lblDev.ForeColor = $Green
    } else {
        $lblDev.Text = 'No DockIR firmware - see the Blaster setup tab'
        $lblDev.ForeColor = $Orange
    }
}

$btnRefresh.Add_Click({ Invoke-Busy 'Looking for the blaster...' { Update-Ports; Update-DeviceLabel } })
$cmbPort.Add_SelectedIndexChanged({ Update-DeviceLabel })
$cmbBoard.Add_SelectedIndexChanged({ $numPin.Value = (Get-DockIRBoardProfiles)[[string]$cmbBoard.SelectedItem].Ir })

$btnFlash.Add_Click({
    Invoke-Busy 'Starting firmware install...' {
        $p = Get-SelectedPort
        $msg = "Build and upload the DockIR firmware to $($p.Port) as '$($cmbBoard.SelectedItem)'?`n`nA console window shows progress."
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
                     elseif (-not $shown -and $cmbShow.SelectedIndex -eq 0) { 'No HDMI codes for this brand - try Show: Inputs and power' }
                     else { "$shown of $total codes" }
}

function Import-Codes([string]$Path, [string]$Source) {
    $script:AllSignals = @(Get-IrdbSignals -Path $Path)
    Update-CodeList
    $filled = @(Set-RemoteFromCodes -OnlyEmpty)
    $extra = if ($filled.Count) { " Remote tab filled in: $($filled -join ', ')." } else { '' }
    Set-Status "$Source - $(@($script:AllSignals).Count) codes.$extra"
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
        Save-State
    }
}

$btnLoad.Add_Click({ Invoke-LoadBrand })
$btnMore.Add_Click({ $menuMore.Show($btnMore, (New-Object System.Drawing.Point 0, $btnMore.Height)) })
$miReload.Add_Click({ Invoke-LoadBrand -Refresh })
foreach ($mi in $miCat.DropDownItems) {
    $mi.Add_Click({ $script:Category = $this.Tag; $cmbBrand.Text = ''; Import-Brands })
}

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
        Set-Status "Sent '$($e.Name)'. If the TV reacted, choose where to use it and click Add."
    }
})
$lvCodes.Add_DoubleClick({ $btnTest.PerformClick() })

$btnAssign.Add_Click({
    Invoke-Busy 'Adding...' {
        $e = Get-SelectedCode
        $step = ConvertTo-Step $e
        $target = [string]$cmbUseFor.SelectedItem
        switch -Wildcard ($target) {
            'When docked' {
                [void]$script:Seqs.Dock.Add($step); Update-Seq 'Dock'; Set-Unsaved 'Dock'
                Set-Status "Added '$($e.Name)' to When docked. Save it on that tab."
            }
            'Blaster button' {
                [void]$script:Seqs.Button.Add($step); Update-Seq 'Button'; Set-Unsaved 'Button'
                Set-Status "Added '$($e.Name)' to Button. Save it to the blaster on that tab."
            }
            'Remote: *' {
                $slot = $target.Substring(8)
                $script:Remote[$slot] = $step
                Update-RemoteButtons
                Save-State
                Set-Status "Remote '$slot' now sends '$($e.Name)'."
            }
        }
    }
})

# ---------------------------------------------------------------- dock + button saving

$btnSave.Add_Click({
    Invoke-Busy 'Saving...' {
        if (-not $script:Seqs.Dock.Count) { throw 'Add at least one code (TV codes tab, Use for: When docked).' }
        $p = Get-SelectedPort
        if (-not $p.VidPid) { throw 'The selected port is not a USB device, so it cannot be used to detect docking.' }
        $script:SavedDock = @($script:Seqs.Dock)
        Save-State
        Install-DockIRAgent
        Update-AgentLabel
        Set-Status 'Saved. To try it: undock, switch the TV to another input, then dock again.'
    }
})

$btnDisable.Add_Click({
    $q = "Stop sending codes when you dock? Your codes stay saved; click Save and enable to turn it back on."
    if ([System.Windows.Forms.MessageBox]::Show($q, 'DockIR', 'OKCancel', 'Question') -ne 'OK') { return }
    Invoke-Busy 'Disabling...' { Uninstall-DockIRAgent; Update-AgentLabel; Set-Status 'Disabled.' }
})

$btnCopyDock.Add_Click({
    $script:Seqs.Button.Clear()
    foreach ($s in $script:Seqs.Dock) { [void]$script:Seqs.Button.Add($s) }
    $numBtnGap.Value = $numGap.Value
    Update-Seq 'Button'; Set-Unsaved 'Button'
})

function Update-ButtonState([int]$Stored) {
    if ($Stored -gt 0) {
        $lblBtnState.Text = "Saved on the blaster ($($script:SavedButton.Count) code(s))"
        if (-not $script:SavedButton.Count) { $lblBtnState.Text = 'The blaster has a code stored from earlier' }
        $lblBtnState.ForeColor = $Green
    } else {
        $lblBtnState.Text = 'Nothing stored - the button does nothing'
        $lblBtnState.ForeColor = $Gray
    }
}

$btnBtnSave.Add_Click({
    Invoke-Busy 'Saving to the blaster...' {
        if (-not $script:Seqs.Button.Count) { throw 'Add at least one code (TV codes tab, Use for: Blaster button), or click Clear.' }
        $sig = Join-DockIRSteps -Steps @($script:Seqs.Button) -GapMs ([int]$numBtnGap.Value)
        $r = Save-DockIRButtonSignal -Port (Get-SelectedPort).Port -Signal $sig
        if ($r -ne 'OK') { throw "Blaster replied: $r" }
        $script:SavedButton = @($script:Seqs.Button)
        Save-State
        Update-ButtonState 1
        Set-Status 'Saved. Press the button on the blaster to try it.'
    }
})

$btnBtnClear.Add_Click({
    Invoke-Busy 'Clearing...' {
        $r = Invoke-DockIRCommand -Port (Get-SelectedPort).Port -Line 'CLEAR'
        if ($r -ne 'OK') { throw "Blaster replied: $r" }
        $script:Seqs.Button.Clear(); Update-Seq 'Button'
        $script:SavedButton = @()
        Save-State
        Update-ButtonState 0
        Set-Status 'Button cleared.'
    }
})

$btnAutoFill.Add_Click({
    if (-not @($script:AllSignals).Count) { Set-Status 'Load your brand on the TV codes tab first.'; return }
    $filled = @(Set-RemoteFromCodes)
    Set-Status $(if ($filled.Count) { "Filled in: $($filled -join ', ')." } else { 'No matching codes in the loaded list.' })
})

# ---------------------------------------------------------------- startup

$form.Add_Shown({
    $cfg = $script:Cfg
    $script:SavedDock = @(); $script:SavedButton = @()
    $cmbBoard.SelectedItem = if ($cfg -and $cfg.PSObject.Properties['Board'] -and $cfg.Board) { $cfg.Board } else { 'M5Stack AtomS3 Lite' }
    if ($cmbBoard.SelectedIndex -lt 0) { $cmbBoard.SelectedIndex = 0 }
    if ($cfg) {
        $numDelay.Value = [Math]::Min(60, [int]$cfg.DelaySeconds)
        $numGap.Value = [Math]::Max(100, [Math]::Min(15000, [int]$cfg.GapMs))
        $script:SavedDock = @($cfg.Steps | Where-Object { $_ })
        foreach ($s in $script:SavedDock) { [void]$script:Seqs.Dock.Add($s) }
        if ($cfg.PSObject.Properties['ButtonSteps']) {
            $numBtnGap.Value = [Math]::Max(100, [Math]::Min(15000, [int]$cfg.ButtonGapMs))
            $script:SavedButton = @($cfg.ButtonSteps | Where-Object { $_ })
            foreach ($s in $script:SavedButton) { [void]$script:Seqs.Button.Add($s) }
        }
        if ($cfg.PSObject.Properties['Remote'] -and $cfg.Remote) {
            foreach ($p in $cfg.Remote.PSObject.Properties) { if ($RemoteSlots.Contains($p.Name)) { $script:Remote[$p.Name] = $p.Value } }
        }
        if ($cfg.PSObject.Properties['Category'] -and $cfg.Category) { $script:Category = $cfg.Category }
        if ($cfg.Brand) { $script:Brand = $cfg.Brand }
    }
    Update-Seq 'Dock'; Update-Seq 'Button'
    Update-RemoteButtons
    Update-AgentLabel
    Invoke-Busy 'Looking for the blaster...' -Quiet { Update-Ports; Update-DeviceLabel }

    $stored = $null
    if ($cmbPort.SelectedIndex -ge 0 -and $script:PortList[$cmbPort.SelectedIndex].PSObject.Properties['Firmware']) {
        $stored = Get-DockIRButtonInfo -Port $script:PortList[$cmbPort.SelectedIndex].Port
    }
    if ($null -ne $stored) { Update-ButtonState $stored } else { $lblBtnState.Text = 'Blaster not connected'; $lblBtnState.ForeColor = $Gray }

    Import-Brands -Quiet
    if ($script:Brand) {
        $cmbBrand.Text = $script:Brand
        $dir = Get-IrdbCachedBrandPath -Category $script:Category -Brand $script:Brand
        if ($dir) { Invoke-Busy 'Loading saved codes...' -Quiet { Import-Codes $dir $script:Brand } }
    }
    if ($Tab) {
        $tabs.SelectedTab = @{ Codes = $tabCodes; Docked = $tabDock; Button = $tabButton; Remote = $tabRemote; Setup = $tabSetup }[$Tab]
    } elseif (-not $script:Seqs.Dock.Count) {
        $tabs.SelectedTab = $(if ($cmbPort.SelectedIndex -ge 0 -and $lblDev.ForeColor -eq $Green) { $tabCodes } else { $tabSetup })
    }
})

[void]$form.ShowDialog()
