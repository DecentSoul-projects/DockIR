# DockIR.ps1 - set up an ESP32 IR blaster that switches your TV's input when you dock.
#
#   .\DockIR.ps1                                     open the setup window
#   .\DockIR.ps1 -FlashFirmware -Port COM4 [-Board "M5Stack AtomS3 Lite"]
#                                                    build + upload the firmware (console)
param(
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
Add-Type -Namespace DockIR -Name Native -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
[void][DockIR.Native]::SetProcessDPIAware()
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------------------------------------------------------------- helpers

function New-Ctl([string]$Type, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$Text = '', $Parent) {
    $c = New-Object "System.Windows.Forms.$Type"
    $c.Location = New-Object System.Drawing.Point $X, $Y
    $c.Size = New-Object System.Drawing.Size $W, $H
    if ($Text) { $c.Text = $Text }
    if ($Parent) { $Parent.Controls.Add($c) }
    $c
}

function Set-Status([string]$Text) {
    $statusLabel.Text = $Text
    [System.Windows.Forms.Application]::DoEvents()
}

function Invoke-Busy([string]$Message, [scriptblock]$Action) {
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    Set-Status $Message
    try { & $Action }
    catch {
        Set-Status "Error: $($_.Exception.Message)"
        [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'DockIR', 'OK', 'Warning')
    }
    finally { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

function Get-SelectedPort {
    $i = $cmbPort.SelectedIndex
    if ($i -lt 0) { throw 'Select the blaster''s COM port first (section 1).' }
    $script:PortList[$i]
}

# ---------------------------------------------------------------- form

$form = New-Object System.Windows.Forms.Form
$form.SuspendLayout()
$form.AutoScaleDimensions = New-Object System.Drawing.SizeF 96, 96
$form.AutoScaleMode = 'Dpi'
$form.Text = 'DockIR - switch your TV input when you dock'
$form.ClientSize = New-Object System.Drawing.Size 860, 690
$form.MinimumSize = New-Object System.Drawing.Size 876, 729
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font 'Segoe UI', 9

# --- 1. blaster
$grpDev = New-Ctl GroupBox 12 8 836 92 '1. IR blaster' $form
$grpDev.Anchor = 'Top,Left,Right'
[void](New-Ctl Label 10 26 85 20 'Port:' $grpDev)
$cmbPort = New-Ctl ComboBox 95 22 300 24 '' $grpDev
$cmbPort.DropDownStyle = 'DropDownList'
$btnRefresh = New-Ctl Button 400 21 75 26 'Refresh' $grpDev
$lblDev = New-Ctl Label 485 26 345 20 '' $grpDev
$lblDev.Anchor = 'Top,Left,Right'

[void](New-Ctl Label 10 60 85 20 'Board:' $grpDev)
$cmbBoard = New-Ctl ComboBox 95 56 200 24 '' $grpDev
$cmbBoard.DropDownStyle = 'DropDownList'
foreach ($b in (Get-DockIRBoardProfiles).Keys) { [void]$cmbBoard.Items.Add($b) }
$btnFlash = New-Ctl Button 300 55 130 26 'Install firmware...' $grpDev
[void](New-Ctl Label 445 60 50 20 'IR pin:' $grpDev)
$numPin = New-Ctl NumericUpDown 495 57 50 24 '' $grpDev
$numPin.Maximum = 48
$btnPin = New-Ctl Button 550 55 70 26 'Set pin' $grpDev
$btnLed = New-Ctl Button 625 55 90 26 'LED test' $grpDev

# --- 2. codes
$grpCodes = New-Ctl GroupBox 12 106 836 336 '2. Find your TV''s codes' $form
$grpCodes.Anchor = 'Top,Left,Right,Bottom'
[void](New-Ctl Label 10 26 60 20 'Category:' $grpCodes)
$cmbCat = New-Ctl ComboBox 75 22 125 24 '' $grpCodes
$cmbCat.DropDownStyle = 'DropDownList'
foreach ($c in Get-IrdbCategories) { [void]$cmbCat.Items.Add($c) }
[void](New-Ctl Label 210 26 45 20 'Brand:' $grpCodes)
$cmbBrand = New-Ctl ComboBox 255 22 190 24 '' $grpCodes
$cmbBrand.AutoCompleteMode = 'SuggestAppend'
$cmbBrand.AutoCompleteSource = 'ListItems'
$btnDownload = New-Ctl Button 450 21 125 26 'Download codes' $grpCodes
$chkRefresh = New-Ctl CheckBox 582 24 110 22 'Re-download' $grpCodes
$btnOpen = New-Ctl Button 695 21 130 26 'Open .ir file...' $grpCodes
$btnOpen.Anchor = 'Top,Right'

[void](New-Ctl Label 10 60 60 20 'Show:' $grpCodes)
$cmbShow = New-Ctl ComboBox 75 56 170 24 '' $grpCodes
$cmbShow.DropDownStyle = 'DropDownList'
[void]$cmbShow.Items.AddRange(@('HDMI inputs', 'Inputs and power', 'Everything'))
$cmbShow.SelectedIndex = 0
[void](New-Ctl Label 255 60 40 20 'Filter:' $grpCodes)
$txtFilter = New-Ctl TextBox 300 56 180 24 '' $grpCodes
$lblCount = New-Ctl Label 490 60 185 20 '' $grpCodes
$lblCount.Anchor = 'Top,Left,Right'
$btnManual = New-Ctl Button 695 55 130 26 'Enter code...' $grpCodes
$btnManual.Anchor = 'Top,Right'

$lvCodes = New-Ctl ListView 10 88 816 204 '' $grpCodes
$lvCodes.Anchor = 'Top,Left,Right,Bottom'
$lvCodes.View = 'Details'
$lvCodes.FullRowSelect = $true
$lvCodes.MultiSelect = $false
$lvCodes.HideSelection = $false
$lvCodes.ShowItemToolTips = $true
foreach ($col in @(@('Function', 100), @('Button name', 230), @('Protocol', 90), @('Code', 220), @('Found in remotes', 150))) {
    [void]$lvCodes.Columns.Add($col[0], $col[1])
}

$btnTest = New-Ctl Button 10 298 130 28 'Test selected' $grpCodes
$btnTest.Anchor = 'Bottom,Left'
$btnAdd = New-Ctl Button 145 298 175 28 'Add to dock sequence' $grpCodes
$btnAdd.Anchor = 'Bottom,Left'
$lblHint = New-Ctl Label 330 304 500 20 'Codes found in more remotes are more likely to work. Test until your TV switches.' $grpCodes
$lblHint.Anchor = 'Bottom,Left,Right'
$lblHint.ForeColor = [System.Drawing.Color]::DimGray

# --- 3. sequence
$grpSeq = New-Ctl GroupBox 12 448 836 214 '3. When the handheld is docked, send:' $form
$grpSeq.Anchor = 'Bottom,Left,Right'
$lstSteps = New-Ctl ListBox 10 24 430 134 '' $grpSeq
$lstSteps.Anchor = 'Top,Left,Right'
$lstSteps.HorizontalScrollbar = $true
$btnUp = New-Ctl Button 450 23 110 26 'Move up' $grpSeq
$btnDown = New-Ctl Button 450 53 110 26 'Move down' $grpSeq
$btnRemove = New-Ctl Button 450 83 110 26 'Remove' $grpSeq
$btnTestSeq = New-Ctl Button 450 113 110 26 'Test sequence' $grpSeq
foreach ($b in $btnUp, $btnDown, $btnRemove, $btnTestSeq) { $b.Anchor = 'Top,Right' }

$lblDelay = New-Ctl Label 575 28 160 20 'Wait after docking (sec):' $grpSeq
$numDelay = New-Ctl NumericUpDown 745 25 70 24 '' $grpSeq
$numDelay.Maximum = 60; $numDelay.Value = 4
$lblGap = New-Ctl Label 575 60 160 20 'Gap between steps (ms):' $grpSeq
$numGap = New-Ctl NumericUpDown 745 57 70 24 '' $grpSeq
$numGap.Minimum = 100; $numGap.Maximum = 15000; $numGap.Increment = 250; $numGap.Value = 1500
$chkButton = New-Ctl CheckBox 575 88 255 40 'Also program the blaster''s button to send the last step' $grpSeq
$chkButton.Checked = $true
foreach ($c in $lblDelay, $numDelay, $lblGap, $numGap, $chkButton) { $c.Anchor = 'Top,Right' }

$btnSave = New-Ctl Button 10 170 210 32 'Save and enable on dock' $grpSeq
$btnSave.Font = New-Object System.Drawing.Font 'Segoe UI', 9, ([System.Drawing.FontStyle]::Bold)
$btnUninstall = New-Ctl Button 225 170 150 32 'Disable / uninstall' $grpSeq
$lblAgent = New-Ctl Label 385 178 440 20 '' $grpSeq
$lblAgent.Anchor = 'Top,Left,Right'

$status = New-Object System.Windows.Forms.StatusStrip
$statusLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
$statusLabel.Spring = $true
$statusLabel.TextAlign = 'MiddleLeft'
[void]$status.Items.Add($statusLabel)
$form.Controls.Add($status)
$form.ResumeLayout($false)

# ---------------------------------------------------------------- state

$script:AllSignals = @()
$script:PortList = @()
$script:Steps = New-Object System.Collections.ArrayList

function Update-AgentLabel {
    $state = Get-DockIRAgentState
    $lblAgent.Text = "Dock agent: $state"
    $lblAgent.ForeColor = if ($state -in 'Running', 'Ready') { [System.Drawing.Color]::DarkGreen } else { [System.Drawing.Color]::DimGray }
}

function Update-Steps {
    $lstSteps.Items.Clear()
    $i = 1
    foreach ($s in $script:Steps) { [void]$lstSteps.Items.Add(('{0}. {1}' -f $i++, $s.Label)) }
}

function Update-Ports {
    $cmbPort.Items.Clear()
    $lblDev.Text = ''
    $ports = @(Get-DockIRPorts)
    $script:PortList = $ports
    foreach ($p in $ports) {
        [void]$cmbPort.Items.Add($(if ($p.Chip) { "$($p.Port) - $($p.Chip)" } else { "$($p.Port) - $($p.Name)" }))
    }
    if (-not $ports.Count) {
        $lblDev.Text = 'No COM ports found - plug in the blaster'
        $lblDev.ForeColor = [System.Drawing.Color]::DarkOrange
        return
    }
    # prefer a port that answers as DockIR, then the first ESP32-type port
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
    $fw = if ($p.PSObject.Properties['Firmware']) { $p.Firmware } else { $null }
    if ($fw) {
        $lblDev.Text = "Ready: $($fw -replace 'DOCKIR','DockIR firmware')"
        $lblDev.ForeColor = [System.Drawing.Color]::DarkGreen
    } else {
        $lblDev.Text = 'No DockIR firmware found - click Install firmware'
        $lblDev.ForeColor = [System.Drawing.Color]::DarkOrange
    }
}

function Update-CodeList {
    $lvCodes.BeginUpdate()
    $lvCodes.Items.Clear()
    $filter = $txtFilter.Text.Trim()
    $shown = 0
    foreach ($e in $script:AllSignals) {
        if ($cmbShow.SelectedIndex -eq 0 -and $e.Category -notlike 'HDMI*') { continue }
        if ($cmbShow.SelectedIndex -eq 1 -and $e.Category -eq 'Other') { continue }
        if ($filter -and -not ("$($e.Category) $($e.Name) $($e.Protocol) $($e.Remotes -join ' ')" -like "*$filter*")) { continue }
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
    $lblCount.Text = if ($script:AllSignals.Count) { "$shown of $(@($script:AllSignals).Count) codes shown" } else { '' }
    if ($script:AllSignals.Count -and -not $shown -and $cmbShow.SelectedIndex -eq 0) {
        $lblCount.Text = 'No HDMI codes for this brand - try "Inputs and power"'
    }
}

function Get-SelectedCode {
    if (-not $lvCodes.SelectedItems.Count) { throw 'Select a code in the list first.' }
    $lvCodes.SelectedItems[0].Tag
}

function ConvertTo-Step($Entry) {
    $enc = ConvertTo-IrTimings $Entry.Signal
    $what = if ($Entry.Category -ne 'Other') { "$($Entry.Category) - " } else { '' }
    [pscustomobject]@{
        Label     = "$what$($Entry.Name)  [$($Entry.Protocol) $($Entry.Code)]"
        Frequency = $enc.Frequency
        Timings   = $enc.Timings
    }
}

function Import-Brands {
    $cat = [string]$cmbCat.SelectedItem
    $cmbBrand.Items.Clear()
    Invoke-Busy "Loading $cat brands..." {
        $brands = @(Get-IrdbBrands -Category $cat)
        $cmbBrand.Items.AddRange([object[]]$brands)
        Set-Status "$($brands.Count) brands in $cat. Pick yours and click Download codes."
    }
}

# ---------------------------------------------------------------- events

$btnRefresh.Add_Click({ Invoke-Busy 'Looking for the blaster...' { Update-Ports; Update-DeviceLabel } })
$cmbPort.Add_SelectedIndexChanged({ Update-DeviceLabel })

$cmbBoard.Add_SelectedIndexChanged({
    $numPin.Value = (Get-DockIRBoardProfiles)[[string]$cmbBoard.SelectedItem].Ir
})

$btnFlash.Add_Click({
    Invoke-Busy 'Starting firmware install...' {
        $p = Get-SelectedPort
        $msg = "Build and upload the DockIR firmware to $($p.Port) as '$($cmbBoard.SelectedItem)'?`n`n" +
               "The first time this installs Arduino CLI and ESP32 support (several hundred MB). A console window shows progress."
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
        Set-Status "Set IR pin to GPIO $([int]$numPin.Value): $r"
    }
})
$btnLed.Add_Click({
    Invoke-Busy 'IR LED on for 3 seconds - look at it through a phone camera...' {
        $r = Invoke-DockIRCommand -Port (Get-SelectedPort).Port -Line 'LEDTEST' -TimeoutMs 6000
        Set-Status "LED test: $r. You should have seen a purple/white glow on the camera."
    }
})

$cmbCat.Add_SelectedIndexChanged({ Import-Brands })

$btnDownload.Add_Click({
    Invoke-Busy 'Downloading codes...' {
        $brand = $cmbBrand.Text.Trim()
        if (-not $brand) { throw 'Pick a brand first.' }
        $match = @($cmbBrand.Items | Where-Object { $_ -eq $brand })
        if (-not $match) { throw "'$brand' is not in the list. Pick a brand from the drop-down." }
        Set-Status "Downloading $brand codes from Flipper-IRDB..."
        $dir = Sync-IrdbBrand -Category ([string]$cmbCat.SelectedItem) -Brand $brand -Refresh:$chkRefresh.Checked
        $script:AllSignals = @(Get-IrdbSignals -Path $dir)
        Update-CodeList
        Set-Status "$brand : $(@($script:AllSignals).Count) unique codes from $(@(Get-ChildItem $dir -Filter *.ir).Count) remotes."
    }
})

$btnOpen.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Flipper IR files (*.ir)|*.ir|All files (*.*)|*.*'
    if ($dlg.ShowDialog() -ne 'OK') { return }
    Invoke-Busy 'Reading file...' {
        $script:AllSignals = @(Get-IrdbSignals -Path $dlg.FileName)
        $cmbShow.SelectedIndex = 2
        Update-CodeList
        Set-Status "$(@($script:AllSignals).Count) codes from $([IO.Path]::GetFileName($dlg.FileName))."
    }
})

$btnManual.Add_Click({
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.AutoScaleDimensions = New-Object System.Drawing.SizeF 96, 96
    $dlg.AutoScaleMode = 'Dpi'
    $dlg.Text = 'Enter an IR code'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ClientSize = New-Object System.Drawing.Size 360, 210
    $dlg.Font = $form.Font
    [void](New-Ctl Label 12 16 100 20 'Name:' $dlg)
    $tName = New-Ctl TextBox 115 13 230 24 'HDMI 1' $dlg
    [void](New-Ctl Label 12 50 100 20 'Protocol:' $dlg)
    $cProto = New-Ctl ComboBox 115 47 230 24 '' $dlg
    $cProto.DropDownStyle = 'DropDownList'
    $cProto.Items.AddRange([object[]](Get-IrProtocols)); $cProto.SelectedIndex = 0
    [void](New-Ctl Label 12 84 100 20 'Address (hex):' $dlg)
    $tAddr = New-Ctl TextBox 115 81 230 24 '' $dlg
    [void](New-Ctl Label 12 118 100 20 'Command (hex):' $dlg)
    $tCmd = New-Ctl TextBox 115 115 230 24 '' $dlg
    $ok = New-Ctl Button 180 165 80 28 'Add' $dlg
    $cancel = New-Ctl Button 265 165 80 28 'Cancel' $dlg
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    if ($dlg.ShowDialog($form) -ne 'OK') { return }
    Invoke-Busy 'Adding code...' {
        $entry = New-IrManualEntry -Protocol $cProto.SelectedItem -Address $tAddr.Text -Command $tCmd.Text -Name $tName.Text
        $script:AllSignals = @($entry) + @($script:AllSignals)
        $txtFilter.Text = ''
        $cmbShow.SelectedIndex = 2
        Update-CodeList
        $lvCodes.Items[0].Selected = $true
        $lvCodes.Select()
        Set-Status "Added '$($entry.Name)' to the list. Click Test selected to try it."
    }
})

$cmbShow.Add_SelectedIndexChanged({ Update-CodeList })
$txtFilter.Add_TextChanged({ Update-CodeList })

$btnTest.Add_Click({
    Invoke-Busy 'Sending...' {
        $e = Get-SelectedCode
        $step = ConvertTo-Step $e
        $r = Send-DockIRSignal -Port (Get-SelectedPort).Port -Signal @($step)
        if ($r -ne 'OK') { throw $r }
        Set-Status "Sent '$($e.Name)'. Did the TV react? If yes, click Add to dock sequence."
    }
})
$lvCodes.Add_DoubleClick({ $btnTest.PerformClick() })

$btnAdd.Add_Click({
    Invoke-Busy 'Adding...' {
        [void]$script:Steps.Add((ConvertTo-Step (Get-SelectedCode)))
        Update-Steps
        $lstSteps.SelectedIndex = $script:Steps.Count - 1
        Set-Status 'Added. Click Save and enable on dock when the sequence is complete.'
    }
})

$btnUp.Add_Click({
    $i = $lstSteps.SelectedIndex
    if ($i -gt 0) { $s = $script:Steps[$i]; $script:Steps.RemoveAt($i); $script:Steps.Insert($i - 1, $s); Update-Steps; $lstSteps.SelectedIndex = $i - 1 }
})
$btnDown.Add_Click({
    $i = $lstSteps.SelectedIndex
    if ($i -ge 0 -and $i -lt $script:Steps.Count - 1) { $s = $script:Steps[$i]; $script:Steps.RemoveAt($i); $script:Steps.Insert($i + 1, $s); Update-Steps; $lstSteps.SelectedIndex = $i + 1 }
})
$btnRemove.Add_Click({
    $i = $lstSteps.SelectedIndex
    if ($i -ge 0) { $script:Steps.RemoveAt($i); Update-Steps }
})
$btnTestSeq.Add_Click({
    Invoke-Busy 'Sending the sequence...' {
        if (-not $script:Steps.Count) { throw 'Add at least one code to the sequence.' }
        $r = Send-DockIRSignal -Port (Get-SelectedPort).Port -Signal @($script:Steps) -GapMs ([int]$numGap.Value)
        if ($r -ne 'OK') { throw $r }
        Set-Status 'Sequence sent.'
    }
})

$btnSave.Add_Click({
    Invoke-Busy 'Saving...' {
        if (-not $script:Steps.Count) { throw 'Add at least one code to the sequence (section 2).' }
        $p = Get-SelectedPort
        if (-not $p.VidPid) { throw 'The selected port is not a USB device, so it cannot be used to detect docking.' }
        $cfg = [pscustomobject]@{
            Version      = 1
            VidPids      = @($p.VidPid)
            Board        = [string]$cmbBoard.SelectedItem
            Category     = [string]$cmbCat.SelectedItem
            Brand        = $cmbBrand.Text
            DelaySeconds = [int]$numDelay.Value
            GapMs        = [int]$numGap.Value
            Steps        = @($script:Steps)
        }
        Save-DockIRConfig $cfg
        $btnMsg = ''
        if ($chkButton.Checked) {
            $r = Save-DockIRButtonSignal -Port $p.Port -Signal $script:Steps[$script:Steps.Count - 1]
            $btnMsg = if ($r -eq 'OK') { ' The blaster''s button now sends the last step.' } else { " (Could not program the button: $r)" }
        }
        Install-DockIRAgent
        Update-AgentLabel
        Set-Status "Saved.$btnMsg"
        [void][System.Windows.Forms.MessageBox]::Show(
            "DockIR is enabled. It starts automatically when you log in.`n`nTo try it: undock, switch the TV to another input, then dock again.$btnMsg",
            'DockIR', 'OK', 'Information')
    }
})

$btnUninstall.Add_Click({
    $q = 'Stop DockIR and remove it from logon? Your saved settings and downloaded codes stay in ' + $env:LOCALAPPDATA + '\DockIR.'
    if ([System.Windows.Forms.MessageBox]::Show($q, 'DockIR', 'OKCancel', 'Question') -ne 'OK') { return }
    Invoke-Busy 'Removing...' { Uninstall-DockIRAgent; Update-AgentLabel; Set-Status 'DockIR disabled.' }
})

# ---------------------------------------------------------------- startup

$form.Add_Shown({
    $cfg = Get-DockIRConfig
    $boardName = if ($cfg -and $cfg.Board) { $cfg.Board } else { 'M5Stack AtomS3 Lite' }
    $cmbBoard.SelectedItem = $boardName
    if ($cmbBoard.SelectedIndex -lt 0) { $cmbBoard.SelectedIndex = 0 }
    if ($cfg) {
        $numDelay.Value = [Math]::Min(60, [int]$cfg.DelaySeconds)
        $numGap.Value = [Math]::Max(100, [Math]::Min(15000, [int]$cfg.GapMs))
        foreach ($s in @($cfg.Steps)) { [void]$script:Steps.Add($s) }
        Update-Steps
    }
    Update-AgentLabel
    Invoke-Busy 'Looking for the blaster...' { Update-Ports; Update-DeviceLabel }
    $cat = if ($cfg -and $cfg.Category) { $cfg.Category } else { 'TVs' }
    $cmbCat.SelectedItem = $cat           # loads the brand list
    if ($cfg -and $cfg.Brand) { $cmbBrand.Text = $cfg.Brand }
})

[void]$form.ShowDialog()
