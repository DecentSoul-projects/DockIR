# DockIR-Agent.ps1 - background agent started at logon by the "DockIR" scheduled task.
# When the IR blaster's USB serial port appears (= the handheld was docked), it waits
# a few seconds and sends the IR steps saved by DockIR.ps1.
#
#   -Once   send the steps now (if the blaster is connected) and exit
param([switch]$Once)

$dataDir    = Join-Path $env:LOCALAPPDATA 'DockIR'
$configPath = Join-Path $dataDir 'config.json'
$logPath    = Join-Path $dataDir 'agent.log'

function Write-Log([string]$Message) {
    try {
        if ((Test-Path $logPath) -and (Get-Item $logPath).Length -gt 200KB) { Move-Item $logPath "$logPath.old" -Force }
        Add-Content $logPath ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message)
    } catch {}
}

function Get-Config {
    try { Get-Content $configPath -Raw | ConvertFrom-Json } catch { $null }
}

function Get-BlasterPorts($VidPids) {
    $patterns = @($VidPids | ForEach-Object { 'VID_{0}&PID_{1}' -f ($_ -split ':') })
    Get-CimInstance Win32_PnPEntity -Filter "Name LIKE '%(COM%'" -ErrorAction SilentlyContinue | Where-Object {
        $id = [string]$_.PNPDeviceID
        @($patterns | Where-Object { $id -like "*$_*" }).Count -gt 0
    } | ForEach-Object { [regex]::Match($_.Name, '\((COM\d+)\)').Groups[1].Value }
}

function Send-Steps([string]$Port, $Config) {
    $sp = New-Object System.IO.Ports.SerialPort $Port, 115200
    $sp.NewLine = "`n"; $sp.ReadTimeout = 3000; $sp.WriteTimeout = 3000
    $sp.DtrEnable = $true; $sp.RtsEnable = $false
    try {
        $sp.Open()
        Start-Sleep -Milliseconds 300
        # confirm it is a DockIR blaster (boards with auto-reset need a moment after opening)
        $ok = $false
        for ($i = 0; $i -lt 4 -and -not $ok; $i++) {
            $sp.DiscardInBuffer(); $sp.WriteLine('PING')
            try { $ok = $sp.ReadLine() -like 'DOCKIR*' } catch { Start-Sleep -Milliseconds 700 }
        }
        if (-not $ok) { Write-Log "$Port did not answer as a DockIR blaster"; return }

        $first = $true
        foreach ($step in $Config.Steps) {
            if (-not $first) { Start-Sleep -Milliseconds ([int]$Config.GapMs) }
            $first = $false
            $sp.WriteLine(('SEND {0} {1}' -f $step.Frequency, (@($step.Timings) -join ' ')))
            $reply = try { $sp.ReadLine().Trim() } catch { 'TIMEOUT' }
            Write-Log "$Port  sent '$($step.Label)' -> $reply"
        }
    } catch {
        Write-Log "$Port  error: $($_.Exception.Message)"
    } finally {
        if ($sp.IsOpen) { $sp.Close() }
    }
}

function Invoke-Docked([string]$Port, [switch]$NoDelay) {
    $cfg = Get-Config          # re-read each time so GUI changes apply without a restart
    if (-not $cfg -or -not $cfg.Steps) { Write-Log 'No steps configured - run DockIR.ps1'; return }
    if (-not $NoDelay) { Start-Sleep -Seconds ([int]$cfg.DelaySeconds) }
    Send-Steps $Port $cfg
}

$cfg = Get-Config
if (-not $cfg) { Write-Log 'No config found - run DockIR.ps1 first'; exit 1 }

if ($Once) {
    $port = @(Get-BlasterPorts $cfg.VidPids) | Select-Object -First 1
    if (-not $port) { Write-Output 'Blaster not connected'; exit 1 }
    Invoke-Docked $port -NoDelay
    Get-Content $logPath -Tail @($cfg.Steps).Count
    exit 0
}

Write-Log "Agent started, watching for $(@($cfg.VidPids) -join ', ')"
$known = @()          # blaster ports present at the last check (empty at start, so logging in while docked also triggers)
$lastNames = $null
while ($true) {
    $names = ([System.IO.Ports.SerialPort]::GetPortNames() | Sort-Object) -join ','
    if ($names -ne $lastNames) {        # cheap check first; only query devices when the port list changes
        $lastNames = $names
        $cfg = Get-Config
        $now = if ($cfg) { @(Get-BlasterPorts $cfg.VidPids) } else { @() }
        foreach ($p in $now) {
            if ($known -notcontains $p) { Write-Log "$p appeared (docked)"; Invoke-Docked $p }
        }
        $known = $now
    }
    Start-Sleep -Seconds 2
}
