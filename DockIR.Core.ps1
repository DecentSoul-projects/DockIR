# DockIR.Core.ps1 - shared functions for DockIR (dot-source this file).
#   - finds the IR blaster on a COM port and talks to its firmware
#   - downloads IR codes from Flipper-IRDB on demand and caches them
#   - parses Flipper .ir files and encodes them to raw mark/space timings
#   - saves the configuration and installs/removes the logon agent
# Works in Windows PowerShell 5.1 and PowerShell 7.

$script:DockIRRoot    = $PSScriptRoot
$script:IrdbRepo      = 'Lucaslhm/Flipper-IRDB'
$script:IrdbBranch    = 'main'
$script:DataDir       = Join-Path $env:LOCALAPPDATA 'DockIR'
$script:CacheDir      = Join-Path $script:DataDir 'cache'
$script:ConfigPath    = Join-Path $script:DataDir 'config.json'
$script:TaskName      = 'DockIR'
$script:KnownUsbVids  = @{
    '303A' = 'Espressif native USB'
    '10C4' = 'CP210x USB-serial'
    '1A86' = 'CH34x USB-serial'
    '0403' = 'FTDI USB-serial'
}

try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

# ---------------------------------------------------------------- board profiles

$script:BoardProfiles = [ordered]@{
    'M5Stack AtomS3 Lite'      = @{ Fqbn = 'esp32:esp32:esp32s3:CDCOnBoot=cdc'; Ir = 4;  Btn = 41; Rgb = 35 }
    'M5Stack Atom Lite'        = @{ Fqbn = 'esp32:esp32:pico32';                Ir = 12; Btn = 39; Rgb = 27 }
    'Generic ESP32-S3 (USB)'   = @{ Fqbn = 'esp32:esp32:esp32s3:CDCOnBoot=cdc'; Ir = 4;  Btn = 0;  Rgb = -1 }
    'Generic ESP32 DevKit'     = @{ Fqbn = 'esp32:esp32:esp32';                 Ir = 4;  Btn = 0;  Rgb = -1 }
}

function Get-DockIRBoardProfiles { $script:BoardProfiles }

# ---------------------------------------------------------------- serial device

function Get-DockIRPorts {
    <# Lists COM ports, flagging the USB chips ESP32 boards use. #>
    Get-CimInstance Win32_PnPEntity -Filter "Name LIKE '%(COM%'" -ErrorAction SilentlyContinue | ForEach-Object {
        $port = [regex]::Match($_.Name, '\((COM\d+)\)').Groups[1].Value
        $m = [regex]::Match([string]$_.PNPDeviceID, 'VID_([0-9A-F]{4})&PID_([0-9A-F]{4})')
        $vid = if ($m.Success) { $m.Groups[1].Value } else { '' }
        $prodId = if ($m.Success) { $m.Groups[2].Value } else { '' }
        [pscustomobject]@{
            Port      = $port
            Name      = $_.Name
            VidPid    = if ($vid) { "${vid}:$prodId" } else { '' }
            Candidate = $script:KnownUsbVids.ContainsKey($vid)
            Chip      = if ($script:KnownUsbVids.ContainsKey($vid)) { $script:KnownUsbVids[$vid] } else { '' }
        }
    } | Where-Object Port | Sort-Object @{ e = { -not $_.Candidate } }, Port
}

function Open-DockIRPort([string]$Port) {
    $sp = New-Object System.IO.Ports.SerialPort $Port, 115200
    $sp.NewLine     = "`n"
    $sp.ReadTimeout = 3000
    $sp.WriteTimeout = 3000
    $sp.DtrEnable   = $true      # native-USB ESP32s only talk once DTR is set
    $sp.RtsEnable   = $false
    $sp.Open()
    Start-Sleep -Milliseconds 300
    $sp.DiscardInBuffer()
    $sp
}

function Send-DockIRLine($SerialPort, [string]$Line, [int]$TimeoutMs = 3000) {
    $SerialPort.ReadTimeout = $TimeoutMs
    $SerialPort.WriteLine($Line)
    try { $SerialPort.ReadLine().Trim() } catch { 'TIMEOUT' }
}

function Invoke-DockIRCommand {
    <# Sends one or more command lines to the blaster; returns the replies. #>
    param([Parameter(Mandatory)][string]$Port, [Parameter(Mandatory)][string[]]$Line, [int]$TimeoutMs = 3000)
    $sp = $null
    try {
        $sp = Open-DockIRPort $Port
        foreach ($l in $Line) { Send-DockIRLine $sp $l $TimeoutMs }
    } catch {
        "ERROR $($_.Exception.Message)"
    } finally {
        if ($sp -and $sp.IsOpen) { $sp.Close() }
    }
}

function Test-DockIRDevice {
    <# Returns the firmware version string ("DOCKIR 1.0") or $null. Retries for boards that reset on open. #>
    param([Parameter(Mandatory)][string]$Port)
    $sp = $null
    try {
        $sp = Open-DockIRPort $Port
        for ($i = 0; $i -lt 3; $i++) {
            $r = Send-DockIRLine $sp 'PING' 1000
            if ($r -like 'DOCKIR*') { return $r }
            Start-Sleep -Milliseconds 700
            $sp.DiscardInBuffer()
        }
    } catch {
    } finally {
        if ($sp -and $sp.IsOpen) { $sp.Close() }
    }
    $null
}

function Find-DockIRDevice {
    foreach ($p in (Get-DockIRPorts | Where-Object Candidate)) {
        $v = Test-DockIRDevice -Port $p.Port
        if ($v) { $p | Add-Member -NotePropertyName Firmware -NotePropertyValue $v -PassThru; return }
    }
}

function Format-DockIRTimings($Signal) {
    '{0} {1}' -f $Signal.Frequency, (($Signal.Timings | ForEach-Object { [int]$_ }) -join ' ')
}

function Send-DockIRSignal {
    <# Sends encoded signals (objects with Frequency + Timings) in order, waiting GapMs between them. #>
    param([Parameter(Mandatory)][string]$Port, [Parameter(Mandatory)][object[]]$Signal, [int]$GapMs = 1500)
    $sp = $null
    try {
        $sp = Open-DockIRPort $Port
        $first = $true
        foreach ($s in $Signal) {
            if (-not $first) { Start-Sleep -Milliseconds $GapMs }
            $first = $false
            $r = Send-DockIRLine $sp ('SEND ' + (Format-DockIRTimings $s))
            if ($r -ne 'OK') { return "Blaster replied: $r" }
        }
        'OK'
    } catch {
        "ERROR $($_.Exception.Message)"
    } finally {
        if ($sp -and $sp.IsOpen) { $sp.Close() }
    }
}

function Join-DockIRSteps {
    <# Joins several encoded steps into one signal, with GapMs of silence between them.
       Used for the blaster's button, which stores a single timing list. All steps must share a carrier. #>
    param([Parameter(Mandatory)][object[]]$Steps, [int]$GapMs = 1500)
    $freqs = @($Steps | ForEach-Object { [int]$_.Frequency } | Sort-Object -Unique)
    if ($freqs.Count -gt 1) { throw 'Button codes must all use the same carrier frequency (codes for the same TV normally do).' }
    $t = New-Object System.Collections.Generic.List[int]
    foreach ($s in $Steps) {
        $st = @($s.Timings | ForEach-Object { [int]$_ })
        if ($st.Count % 2 -eq 0) { $st = $st[0..($st.Count - 2)] }   # must end on a mark before the gap
        if ($t.Count) { $t.Add($GapMs * 1000) }
        $t.AddRange([int[]]$st)
    }
    if ($t.Count -gt 1000) { throw "Too many codes for the button ($($t.Count) timings, the blaster stores up to 1000). Remove a step." }
    [pscustomobject]@{ Frequency = $freqs[0]; Timings = $t.ToArray() }
}

function Get-DockIRButtonInfo {
    <# Returns @{ Press = n; Hold = n } timings stored for the blaster's button (Hold is $null on firmware 1.0), or $null. #>
    param([Parameter(Mandatory)][string]$Port)
    $r = [string](Invoke-DockIRCommand -Port $Port -Line 'INFO')
    $m = [regex]::Match($r, 'SAVED (\d+)(?: HOLD (\d+))?')
    if (-not $m.Success) { return $null }
    [pscustomobject]@{
        Press = [int]$m.Groups[1].Value
        Hold  = if ($m.Groups[2].Success) { [int]$m.Groups[2].Value } else { $null }
    }
}

function Test-DockIRFirmwareAtLeast([string]$Firmware, [string]$Version) {
    $m = [regex]::Match([string]$Firmware, 'DOCKIR (\d+\.\d+)')
    $m.Success -and ([version]$m.Groups[1].Value -ge [version]$Version)
}

function Set-DockIRButton {
    <# Writes (or clears, when Steps is empty) the codes for a button press or hold. #>
    param([Parameter(Mandatory)][string]$Port, [ValidateSet('Press', 'Hold')][string]$Action = 'Press', [object[]]$Steps = @(), [int]$GapMs = 1500)
    $suffix = if ($Action -eq 'Hold') { 'HOLD' } else { '' }
    if (-not @($Steps).Count) { return Invoke-DockIRCommand -Port $Port -Line "CLEAR$suffix" }
    $sig = Join-DockIRSteps -Steps $Steps -GapMs $GapMs
    Invoke-DockIRCommand -Port $Port -Line ("SAVE$suffix " + (Format-DockIRTimings $sig))
}

function Save-DockIRButtonSignal {
    <# Stores one signal on the blaster so its physical button sends it. #>
    param([Parameter(Mandatory)][string]$Port, [Parameter(Mandatory)]$Signal)
    Invoke-DockIRCommand -Port $Port -Line ('SAVE ' + (Format-DockIRTimings $Signal))
}

# ---------------------------------------------------------------- Flipper-IRDB download

function Invoke-GitHubApi([string]$Path) {
    $uri = "https://api.github.com/repos/$script:IrdbRepo/contents/$Path`?ref=$script:IrdbBranch"
    try {
        # assign first: PS 5.1 emits a JSON array as one object; outputting the variable enumerates it
        $r = Invoke-RestMethod -Uri $uri -Headers @{ 'User-Agent' = 'DockIR'; 'Accept' = 'application/vnd.github+json' } -TimeoutSec 30
        $r
    } catch {
        $code = $null
        try { $code = [int]$_.Exception.Response.StatusCode } catch {}
        if ($code -eq 403 -or $code -eq 429) { throw 'GitHub rate limit reached (60 lookups per hour). Try again later - already downloaded brands still work offline.' }
        throw "Could not reach GitHub: $($_.Exception.Message)"
    }
}

function Get-IrdbCategories {
    @('TVs', 'Projectors', 'Monitors', 'Soundbars', 'Audio_Receivers', 'Streaming_Devices')
}

function Get-IrdbBrands {
    <# Brand folders for a category; cached for 7 days. #>
    param([string]$Category = 'TVs', [switch]$Refresh)
    $cache = Join-Path $script:CacheDir "$Category\_brands.json"
    if (-not $Refresh -and (Test-Path $cache) -and ((Get-Item $cache).LastWriteTime -gt (Get-Date).AddDays(-7))) {
        $cached = Get-Content $cache -Raw | ConvertFrom-Json   # PS 5.1: assign, then enumerate
        return @($cached | ForEach-Object { $_ })
    }
    try {
        $items = Invoke-GitHubApi ([uri]::EscapeDataString($Category))
    } catch {
        if (Test-Path $cache) {                                  # offline: use the old list
            $cached = Get-Content $cache -Raw | ConvertFrom-Json
            return @($cached | ForEach-Object { $_ })
        }
        throw
    }
    $brands = @($items | Where-Object type -eq 'dir' | ForEach-Object name | Sort-Object)
    New-Item -ItemType Directory -Force (Split-Path $cache) | Out-Null
    ConvertTo-Json -InputObject $brands | Set-Content $cache -Encoding UTF8
    $brands
}

function Get-IrdbFileList([string]$Path, [int]$Depth = 0) {
    $escaped = ($Path -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
    foreach ($item in @(Invoke-GitHubApi $escaped)) {
        if ($item.type -eq 'file' -and $item.name -like '*.ir') {
            [pscustomobject]@{ Path = $item.path; Url = $item.download_url }
        } elseif ($item.type -eq 'dir' -and $Depth -lt 2) {
            Get-IrdbFileList $item.path ($Depth + 1)
        }
    }
}

function Get-IrdbCachedBrandPath {
    <# The local folder of an already-downloaded brand, or $null. Never touches the network. #>
    param([string]$Category = 'TVs', [Parameter(Mandatory)][string]$Brand)
    $dir = Join-Path $script:CacheDir "$Category\$Brand"
    if ((Test-Path $dir) -and (Get-ChildItem $dir -Filter *.ir -ErrorAction SilentlyContinue | Select-Object -First 1)) { $dir }
}

function Sync-IrdbBrand {
    <# Downloads every .ir file for a brand into the cache (parallel). Returns the local folder. #>
    param([string]$Category = 'TVs', [Parameter(Mandatory)][string]$Brand, [switch]$Refresh)
    $dir = Join-Path $script:CacheDir "$Category\$Brand"
    $stamp = Join-Path $dir '_complete'
    if (-not $Refresh -and (Test-Path $stamp)) { return $dir }

    $files = @(Get-IrdbFileList "$Category/$Brand")
    if (-not $files.Count) { throw "No .ir files found for $Brand." }
    New-Item -ItemType Directory -Force $dir | Out-Null

    Add-Type -AssemblyName System.Net.Http
    $client = New-Object System.Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromSeconds(60)
    $client.DefaultRequestHeaders.UserAgent.ParseAdd('DockIR')
    $written = 0; $failed = 0
    try {
        $prefix = "$Category/$Brand/"
        for ($i = 0; $i -lt $files.Count; $i += 16) {
            $batch = @($files[$i..([Math]::Min($i + 15, $files.Count - 1))])
            $tasks = @($batch | ForEach-Object { $client.GetStringAsync([uri]$_.Url) })
            try { [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$tasks) } catch {}
            for ($j = 0; $j -lt $batch.Count; $j++) {
                if ($tasks[$j].Status -ne 'RanToCompletion') { $failed++; continue }
                $rel = $batch[$j].Path.Substring($prefix.Length) -replace '[\\/]', '__'
                [IO.File]::WriteAllText((Join-Path $dir $rel), $tasks[$j].Result)
                $written++
            }
        }
    } finally {
        $client.Dispose()
    }
    if (-not $written) { throw "Could not download the $Brand codes. Check your internet connection." }
    if (-not $failed) { Set-Content $stamp (Get-Date -Format o) }   # partial downloads are retried next time
    $dir
}

# ---------------------------------------------------------------- .ir parsing + classification

function ConvertFrom-FlipperIr {
    <# Parses Flipper IR file text into signal objects. #>
    param([Parameter(Mandatory)][string]$Text, [string]$Source = '')
    $signals = New-Object System.Collections.Generic.List[object]
    $cur = $null
    $flush = {
        if ($cur -and $cur.Contains('name') -and $cur.Contains('type')) {
            $signals.Add([pscustomobject]@{
                Name      = $cur['name']
                Type      = $cur['type']
                Protocol  = if ($cur.Contains('protocol')) { $cur['protocol'] } else { '' }
                Address   = if ($cur.Contains('address')) { $cur['address'] } else { '' }
                Command   = if ($cur.Contains('command')) { $cur['command'] } else { '' }
                Frequency = if ($cur.Contains('frequency')) { [int]$cur['frequency'] } else { 38000 }
                Data      = if ($cur.Contains('data')) { $cur['data'] } else { '' }
                Source    = $Source
            })
        }
    }
    foreach ($raw in ($Text -split "`r?`n")) {
        $line = $raw.Trim()
        if ($line -eq '' -or $line.StartsWith('#')) { continue }
        $i = $line.IndexOf(':')
        if ($i -lt 1) { continue }
        $key = $line.Substring(0, $i).Trim().ToLowerInvariant()
        $val = $line.Substring($i + 1).Trim()
        if ($key -eq 'name') { . $flush; $cur = @{} }
        if ($null -eq $cur) { continue }
        if ($key -eq 'data' -and $cur.Contains('data')) { $cur['data'] += " $val" } else { $cur[$key] = $val }
    }
    . $flush
    $signals
}

function Get-IrSignalCategory([string]$Name) {
    $n = $Name.ToLowerInvariant() -replace '[_\-\.]', ' '
    $hd = [regex]::Match($n, 'hdmi\s*(\d)')
    if ($hd.Success)                                     { return "HDMI $($hd.Groups[1].Value)" }
    if ($n -match '(^|\s)(power|pwr)\s*on\b|^on$')       { return 'Power on' }
    if ($n -match '(^|\s)(power|pwr)\s*off\b|^off$')     { return 'Power off' }
    if ($n -match '^(power|pwr|power toggle|standby|on off|on/off)$') { return 'Power' }
    if ($n -match '^(input|source|src|inputs|input select|av tv|tv av|tv/av|av/tv|input source|ext)$') { return 'Input/Source' }
    if ($n -match 'input|source') { return 'Input (other)' }
    'Other'
}

function Get-IrSignalKey($s) {
    if ($s.Type -eq 'parsed') { return "$($s.Protocol)|$($s.Address)|$($s.Command)".ToUpperInvariant() }
    'raw|' + $s.Frequency + '|' + $s.Data
}

# Power-on-only codes: unlike the usual power toggle, they never turn a TV off. Most remotes have no
# such button, so the database rarely has them. Each is sent like a button held for about a second,
# because a TV in standby can ignore a short press (confirmed on a Samsung).
$script:PowerOnCodes = @{
    Samsung = @{ Protocol = 'Samsung32'; Address = '07 00 00 00'; Command = '99 00 00 00'; Frames = 10 }   # 0xE0E09966 - tested
    LG      = @{ Protocol = 'NEC';       Address = '04 00 00 00'; Command = 'C4 00 00 00'; Frames = 10 }   # 0x20DF23DC - LG manuals: "Only Power On"
    Sony    = @{ Protocol = 'SIRC';      Address = '01 00 00 00'; Command = '2E 00 00 00'; Frames = 22 }   # 0x750 - in Flipper-IRDB and Tasmota's list
    Vizio   = @{ Protocol = 'NEC';       Address = '04 00 00 00'; Command = '2A 00 00 00'; Frames = 10 }   # 0x20DF54AB - VF552XVT, from an installer forum; unconfirmed
    TCL     = @{ Protocol = 'NECext';    Address = 'EA C7 00 00'; Command = '68 97 00 00'; Frames = 10 }   # 0x57E316E9 - Roku models only; unconfirmed
}

function Get-BuiltInSignals([string]$Category, [string]$Brand) {
    <# Useful codes that remotes don't have, so the database usually doesn't either. #>
    if ($Category -ne 'TVs' -or -not $script:PowerOnCodes.ContainsKey($Brand)) { return }
    $c = $script:PowerOnCodes[$Brand]
    [pscustomobject]@{
        Name = 'Power on'; Type = 'parsed'; Protocol = $c.Protocol; Address = $c.Address; Command = $c.Command
        Frequency = 38000; Data = ''; Source = 'DockIR built-in'; Frames = $c.Frames
    }
}
function Get-IrdbSignals {
    <# All signals in a downloaded brand folder (or one .ir file), de-duplicated, with how many remotes contain each. #>
    param([Parameter(Mandatory)][string]$Path)
    $files = if (Test-Path $Path -PathType Container) { Get-ChildItem $Path -Filter *.ir } else { Get-Item $Path }
    $map = [ordered]@{}
    if (Test-Path $Path -PathType Container) {
        $dir = Get-Item $Path
        foreach ($s in Get-BuiltInSignals $dir.Parent.Name $dir.Name) {
            $map[(Get-IrSignalKey $s)] = [pscustomobject]@{
                Category = Get-IrSignalCategory $s.Name
                Name     = $s.Name
                Protocol = $s.Protocol
                Code     = "addr $($s.Address -replace ' 00 00 00$| 00 00$', '') cmd $($s.Command -replace ' 00 00 00$| 00 00$', '')"
                Remotes  = @($s.Source)
                Signal   = $s
            }
        }
    }
    foreach ($f in $files) {
        $remote = [IO.Path]::GetFileNameWithoutExtension($f.Name) -replace '__', '/'
        foreach ($s in (ConvertFrom-FlipperIr -Text ([IO.File]::ReadAllText($f.FullName)) -Source $remote)) {
            $key = Get-IrSignalKey $s
            if ($map.Contains($key)) {
                $e = $map[$key]
                if ($e.Remotes -notcontains $remote) { $e.Remotes += $remote }
                if ($e.Category -eq 'Other') {
                    $c = Get-IrSignalCategory $s.Name
                    if ($c -ne 'Other') { $e.Category = $c; $e.Name = $s.Name }
                }
            } else {
                $map[$key] = [pscustomobject]@{
                    Category = Get-IrSignalCategory $s.Name
                    Name     = $s.Name
                    Protocol = if ($s.Type -eq 'raw') { 'RAW' } else { $s.Protocol }
                    Code     = if ($s.Type -eq 'raw') { "$([math]::Round($s.Frequency / 1000))kHz, $(@($s.Data -split '\s+').Count) timings" } else { "addr $(($s.Address -replace ' 00 00 00$| 00 00$','').ToUpper()) cmd $(($s.Command -replace ' 00 00 00$| 00 00$','').ToUpper())" }
                    Remotes  = @($remote)
                    Signal   = $s
                }
            }
        }
    }
    $map.Values | Sort-Object @{ e = { $_.Category -eq 'Other' } }, Category, @{ e = { -$_.Remotes.Count } }, Name
}

function Get-IrProtocols {
    @('NEC', 'NECext', 'NEC42', 'NEC42ext', 'Samsung32', 'SIRC', 'SIRC15', 'SIRC20', 'RC5', 'RC5X', 'RC6', 'Kaseikyo', 'RCA', 'Pioneer')
}

function New-IrManualEntry {
    <# Builds a list entry from a hand-typed code. Address/command are hex numbers, e.g. "07" / "C2" or "0x7F00". #>
    param([Parameter(Mandatory)][string]$Protocol, [Parameter(Mandatory)][string]$Address, [Parameter(Mandatory)][string]$Command, [string]$Name = 'Manual code')
    $toBytes = {
        param($hex)
        $h = ($hex.Trim() -replace '^0x', '' -replace '\s', '')
        if ($h -notmatch '^[0-9A-Fa-f]{1,8}$') { throw "'$hex' is not a hex number." }
        $v = [Convert]::ToUInt32($h, 16)
        (0..3 | ForEach-Object { '{0:X2}' -f (($v -shr (8 * $_)) -band 0xFF) }) -join ' '
    }
    $sig = [pscustomobject]@{
        Name = $Name; Type = 'parsed'; Protocol = $Protocol
        Address = & $toBytes $Address; Command = & $toBytes $Command
        Frequency = 38000; Data = ''; Source = 'manual'
    }
    [void](ConvertTo-IrTimings $sig)   # validate
    [pscustomobject]@{
        Category = Get-IrSignalCategory $Name
        Name     = $Name
        Protocol = $Protocol
        Code     = "addr $($Address.ToUpper()) cmd $($Command.ToUpper())"
        Remotes  = @('entered by hand')
        Signal   = $sig
    }
}

# ---------------------------------------------------------------- encoders (Flipper protocol definitions)

function ConvertFrom-HexBytes([string]$Hex) {
    [uint64]$v = 0
    $bytes = @($Hex -split '\s+' | Where-Object { $_ } | ForEach-Object { [Convert]::ToByte($_, 16) })
    for ($i = $bytes.Count - 1; $i -ge 0; $i--) { $v = ($v -shl 8) -bor $bytes[$i] }
    $v
}

function Get-BitsLsb([uint64]$Value, [int]$Count) {
    for ($i = 0; $i -lt $Count; $i++) { [int](($Value -shr $i) -band 1) }
}

function Get-BitsMsb([uint64]$Value, [int]$Count) {
    for ($i = $Count - 1; $i -ge 0; $i--) { [int](($Value -shr $i) -band 1) }
}

function Get-BytesBitsLsb([byte[]]$Bytes, [int]$Count) {
    $n = 0
    foreach ($b in $Bytes) { for ($i = 0; $i -lt 8 -and $n -lt $Count; $i++, $n++) { [int](($b -shr $i) -band 1) } }
}

# Pulse-distance / pulse-width frame: preamble, bits, optional stop mark. Returns timings (mark first, ends on mark).
function New-PdwmFrame([int]$PreMark, [int]$PreSpace, [int[]]$Bits, [int]$B1Mark, [int]$B1Space, [int]$B0Mark, [int]$B0Space) {
    $t = New-Object System.Collections.Generic.List[int]
    if ($PreMark) { $t.Add($PreMark); $t.Add($PreSpace) }
    if ($B1Space -eq $B0Space) {
        # pulse width (SIRC): mark carries the bit, fixed space between bits, ends on the last mark
        for ($i = 0; $i -lt $Bits.Count; $i++) {
            $t.Add($(if ($Bits[$i]) { $B1Mark } else { $B0Mark }))
            if ($i -lt $Bits.Count - 1) { $t.Add($B1Space) }
        }
    } else {
        # pulse distance (NEC, Samsung, Kaseikyo, ...): fixed mark, space carries the bit, then a stop mark
        foreach ($b in $Bits) { $t.Add($(if ($b) { $B1Mark } else { $B0Mark })); $t.Add($(if ($b) { $B1Space } else { $B0Space })) }
        $t.Add($B1Mark)
    }
    , $t.ToArray()
}

# Manchester: list of half-bit levels (1 = carrier on) -> merged timings starting with a mark.
function ConvertFrom-HalfBits([System.Collections.Generic.List[object]]$Halves) {
    $t = New-Object System.Collections.Generic.List[int]
    $level = -1
    foreach ($h in $Halves) {
        $lv = $h[0]; $d = $h[1]
        if ($t.Count -eq 0 -and $lv -eq 0) { continue }       # drop leading space
        if ($lv -eq $level) { $t[$t.Count - 1] += $d } else { $t.Add($d); $level = $lv }
    }
    if ($t.Count % 2 -eq 0) { $t.RemoveAt($t.Count - 1) }     # drop trailing space
    , $t.ToArray()
}

# Joins frames into one train with a fixed frame period (start-to-start) or fixed gap.
function Join-IrFrames([object[]]$Frames, [int]$PeriodUs = 0, [int]$GapUs = 0) {
    $t = New-Object System.Collections.Generic.List[int]
    for ($i = 0; $i -lt $Frames.Count; $i++) {
        $f = [int[]]$Frames[$i]
        $t.AddRange($f)
        if ($i -lt $Frames.Count - 1) {
            $sum = ($f | Measure-Object -Sum).Sum
            $gap = if ($PeriodUs) { [Math]::Max(5000, $PeriodUs - $sum) } else { $GapUs }
            $t.Add([int]$gap)
        }
    }
    , $t.ToArray()
}

function New-HeldFrames($Signal, [int[]]$First, [int[]]$Repeat, [int]$Default) {
    <# The frame list for one press. Remotes repeat while a button is held, and some codes (power on)
       only register that way; Signal.Frames overrides the protocol's normal short-press count. #>
    $n = if ($Signal.PSObject.Properties['Frames'] -and $Signal.Frames) { [int]$Signal.Frames } else { $Default }
    $list = New-Object object[] $n
    $list[0] = $First
    for ($i = 1; $i -lt $n; $i++) { $list[$i] = $Repeat }
    , $list
}

function ConvertTo-IrTimings {
    <# Encodes a parsed or raw Flipper signal to @{ Frequency; Timings }. Throws for unsupported protocols. #>
    param([Parameter(Mandatory)]$Signal)
    if ($Signal.Type -eq 'raw') {
        $t = @($Signal.Data -split '\s+' | Where-Object { $_ } | ForEach-Object { [int][Math]::Abs([int]$_) })
        if ($t.Count -gt 1000) { throw 'Raw signal too long for the blaster (over 1000 timings).' }
        return [pscustomobject]@{ Frequency = [int]$Signal.Frequency; Timings = $t }
    }

    [uint64]$a = ConvertFrom-HexBytes $Signal.Address
    [uint64]$c = ConvertFrom-HexBytes $Signal.Command
    $freq = 38000
    switch -Regex ($Signal.Protocol) {
        '^NEC(ext)?$' {
            if ($Signal.Protocol -eq 'NEC') {
                $bytes = [byte[]]@(($a -band 0xFF), ((-bnot $a) -band 0xFF), ($c -band 0xFF), ((-bnot $c) -band 0xFF))
            } else {
                $bytes = [byte[]]@(($a -band 0xFF), (($a -shr 8) -band 0xFF), ($c -band 0xFF), (($c -shr 8) -band 0xFF))
            }
            $frame = New-PdwmFrame 9000 4500 @(Get-BytesBitsLsb $bytes 32) 560 1690 560 560
            $repeat = [int[]]@(9000, 2250, 560)
            $t = Join-IrFrames (New-HeldFrames $Signal $frame $repeat 2) -PeriodUs 110000
            break
        }
        '^NEC42(ext)?$' {
            if ($Signal.Protocol -eq 'NEC42') {
                $bits = @(Get-BitsLsb ($a -band 0x1FFF) 13) + @(Get-BitsLsb ((-bnot $a) -band 0x1FFF) 13) +
                        @(Get-BitsLsb ($c -band 0xFF) 8) + @(Get-BitsLsb ((-bnot $c) -band 0xFF) 8)
            } else {
                $bits = @(Get-BitsLsb ($a -band 0x3FFFFFF) 26) + @(Get-BitsLsb ($c -band 0xFFFF) 16)
            }
            $frame = New-PdwmFrame 9000 4500 $bits 560 1690 560 560
            $t = Join-IrFrames @($frame, [int[]]@(9000, 2250, 560)) -PeriodUs 110000
            break
        }
        '^Samsung32$' {
            $bytes = [byte[]]@(($a -band 0xFF), ($a -band 0xFF), ($c -band 0xFF), ((-bnot $c) -band 0xFF))
            $frame = New-PdwmFrame 4500 4500 @(Get-BytesBitsLsb $bytes 32) 550 1650 550 550
            $t = Join-IrFrames (New-HeldFrames $Signal $frame $frame 2) -PeriodUs 108000
            break
        }
        '^SIRC(15|20)?$' {
            $freq = 40000
            $abits = switch ($Signal.Protocol) { 'SIRC' { 5 } 'SIRC15' { 8 } 'SIRC20' { 13 } }
            $bits = @(Get-BitsLsb ($c -band 0x7F) 7) + @(Get-BitsLsb $a $abits)
            $frame = New-PdwmFrame 2400 600 $bits 1200 600 600 600
            $t = Join-IrFrames (New-HeldFrames $Signal $frame $frame 3) -PeriodUs 45000
            break
        }
        '^RC5X?$' {
            $freq = 36000
            $h = 888
            $s2 = if ($Signal.Protocol -eq 'RC5') { 1 } else { 0 }
            $bits = @(1, $s2, 0) + @(Get-BitsMsb ($a -band 0x1F) 5) + @(Get-BitsMsb ($c -band 0x3F) 6)
            $halves = New-Object System.Collections.Generic.List[object]
            foreach ($b in $bits) {   # RC5: 1 = space then mark, 0 = mark then space
                if ($b) { $halves.Add(@(0, $h)); $halves.Add(@(1, $h)) } else { $halves.Add(@(1, $h)); $halves.Add(@(0, $h)) }
            }
            $frame = ConvertFrom-HalfBits $halves
            $t = Join-IrFrames @($frame, $frame) -PeriodUs 113778
            break
        }
        '^RC6$' {
            $freq = 36000
            $h = 444
            $halves = New-Object System.Collections.Generic.List[object]
            $halves.Add(@(1, 2666)); $halves.Add(@(0, 889))
            $add = { param($bit, $len) if ($bit) { $halves.Add(@(1, $len)); $halves.Add(@(0, $len)) } else { $halves.Add(@(0, $len)); $halves.Add(@(1, $len)) } }
            & $add 1 $h                                   # start bit
            foreach ($m in 0, 0, 0) { & $add $m $h }       # mode 0
            & $add 0 ($h * 2)                             # toggle bit (double length)
            foreach ($b in @(Get-BitsMsb ($a -band 0xFF) 8) + @(Get-BitsMsb ($c -band 0xFF) 8)) { & $add $b $h }
            $frame = ConvertFrom-HalfBits $halves
            $t = Join-IrFrames @($frame, $frame) -PeriodUs 106700
            break
        }
        '^Kaseikyo$' {
            $freq = 37000
            $id = ($a -shr 24) -band 3; $vendor = ($a -shr 8) -band 0xFFFF
            $g1 = ($a -shr 4) -band 0xF; $g2 = $a -band 0xF
            $d0 = $vendor -band 0xFF; $d1 = ($vendor -shr 8) -band 0xFF
            $vp = $d0 -bxor $d1; $vp = ($vp -band 0xF) -bxor ($vp -shr 4)
            $d2 = ($vp -band 0xF) -bor ($g1 -shl 4)
            $d3 = ($g2 -band 0xF) -bor (($c -band 0xF) -shl 4)
            $d4 = (($id -shl 6) -bor ($c -shr 4)) -band 0xFF
            $d5 = $d2 -bxor $d3 -bxor $d4
            $bytes = [byte[]]@($d0, $d1, $d2, $d3, $d4, $d5)
            $frame = New-PdwmFrame 3456 1728 @(Get-BytesBitsLsb $bytes 48) 432 1296 432 432
            $t = Join-IrFrames @($frame, $frame) -PeriodUs 130000
            break
        }
        '^RCA$' {
            $v = ($a -band 0xF) -bor (($c -band 0xFF) -shl 4) -bor (((-bnot $a) -band 0xF) -shl 12) -bor (((-bnot $c) -band 0xFF) -shl 16)
            $frame = New-PdwmFrame 4000 4000 @(Get-BitsLsb $v 24) 500 2000 500 1000
            $t = Join-IrFrames @($frame, $frame) -GapUs 8000
            break
        }
        '^Pioneer$' {
            $freq = 40000
            $bytes = [byte[]]@(($a -band 0xFF), ((-bnot $a) -band 0xFF), ($c -band 0xFF), ((-bnot $c) -band 0xFF), 0)
            $frame = New-PdwmFrame 8500 4225 @(Get-BytesBitsLsb $bytes 33) 500 1500 500 500
            $t = Join-IrFrames @($frame, $frame) -GapUs 26000
            break
        }
        default { throw "Protocol '$($Signal.Protocol)' is not supported yet." }
    }
    [pscustomobject]@{ Frequency = $freq; Timings = [int[]]$t }
}

# ---------------------------------------------------------------- config + agent install

function Get-DockIRConfig {
    if (Test-Path $script:ConfigPath) { Get-Content $script:ConfigPath -Raw | ConvertFrom-Json }
}

function Save-DockIRConfig($Config) {
    New-Item -ItemType Directory -Force $script:DataDir | Out-Null
    $Config | ConvertTo-Json -Depth 8 | Set-Content $script:ConfigPath -Encoding UTF8
}

function New-DockIRShortcut {
    <# Puts (or refreshes) a DockIR shortcut on the desktop. Returns its path. #>
    param([string]$Folder = [Environment]::GetFolderPath('Desktop'))
    $path = Join-Path $Folder 'DockIR.lnk'
    $psArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $script:DockIRRoot 'DockIR.ps1')`""
    $conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
    $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($path)
    if (Test-Path $conhost) {
        $lnk.TargetPath = $conhost
        $lnk.Arguments = "--headless powershell.exe $psArgs"      # no console window, see Install-DockIRAgent
    } else {
        $lnk.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $lnk.Arguments = $psArgs
    }
    $lnk.WorkingDirectory = $script:DockIRRoot
    $lnk.IconLocation = "$(Join-Path $script:DockIRRoot 'DockIR.ico'),0"
    $lnk.Description = 'DockIR - TV control for docked handhelds'
    $lnk.Save()
    $path
}

function Update-DockIRShortcut {
    <# Called when the window opens: adds the desktop shortcut the first time, and re-points it if DockIR
       was moved or updated in a new folder. A shortcut the user deleted is not put back.
       Returns the path only when the shortcut was newly added. #>
    param([string]$Folder = [Environment]::GetFolderPath('Desktop'), [string]$Marker = (Join-Path $script:DataDir 'shortcut-added'))
    if ($script:DockIRRoot -like "$([IO.Path]::GetTempPath().TrimEnd('\'))\*") { return }      # opened from inside the zip
    $path = Join-Path $Folder 'DockIR.lnk'
    if (Test-Path $path) {
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($path)
        if ($lnk.WorkingDirectory -ne $script:DockIRRoot) { [void](New-DockIRShortcut -Folder $Folder) }
    } elseif (-not (Test-Path $Marker)) {
        New-DockIRShortcut -Folder $Folder
    }
    New-Item -ItemType Directory -Force (Split-Path $Marker) | Out-Null
    [IO.File]::WriteAllText($Marker, '')
}

function Install-DockIRAgent {
    <# Copies the agent to %LOCALAPPDATA%\DockIR and registers a per-user logon task. No admin needed. #>
    New-Item -ItemType Directory -Force $script:DataDir | Out-Null
    $agent = Join-Path $script:DataDir 'DockIR-Agent.ps1'
    Copy-Item (Join-Path $script:DockIRRoot 'DockIR-Agent.ps1') $agent -Force

    $user = "$env:USERDOMAIN\$env:USERNAME"
    # Windows 11's default console (Windows Terminal) ignores -WindowStyle Hidden and leaves an empty
    # window open, so run PowerShell inside a headless console host instead.
    $psArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$agent`""
    $conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
    $action = if (Test-Path $conhost) {
        New-ScheduledTaskAction -Execute $conhost -Argument "--headless powershell.exe $psArgs"
    } else {
        New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $psArgs
    }
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) `
                    -MultipleInstances IgnoreNew -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    Stop-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    Register-ScheduledTask -TaskName $script:TaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal `
        -Description 'DockIR: sends TV IR commands when the handheld is docked' -Force | Out-Null
    Start-ScheduledTask -TaskName $script:TaskName
}

function Uninstall-DockIRAgent {
    Stop-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false -ErrorAction SilentlyContinue
}

function Get-DockIRAgentState {
    $t = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    if ($t) { [string]$t.State } else { 'Not installed' }
}

# ---------------------------------------------------------------- firmware flashing (arduino-cli)

function Get-ArduinoCli {
    $c = Get-Command arduino-cli -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $p = Join-Path $env:ProgramFiles 'Arduino CLI\arduino-cli.exe'
    if (Test-Path $p) { return $p }
    $null
}

function Install-DockIRFirmware {
    <# Installs arduino-cli + ESP32 core if needed, then builds and uploads the firmware. Writes progress to the console. #>
    param([Parameter(Mandatory)][string]$Port, [string]$Board = 'M5Stack AtomS3 Lite')
    $bp = $script:BoardProfiles[$Board]
    if (-not $bp) { throw "Unknown board '$Board'." }

    $cli = Get-ArduinoCli
    if (-not $cli) {
        Write-Host 'Installing Arduino CLI (winget)...' -ForegroundColor Cyan
        winget install --id ArduinoSA.CLI -e --accept-source-agreements --accept-package-agreements --disable-interactivity
        $cli = Get-ArduinoCli
        if (-not $cli) { throw 'Arduino CLI install failed. Install it from https://arduino.github.io/arduino-cli/ and retry.' }
    }
    $installed = & $cli core list 2>$null | Select-String '^esp32:esp32\s'
    if (-not $installed) {
        Write-Host 'Installing ESP32 board support (one-time, a few hundred MB)...' -ForegroundColor Cyan
        & $cli core update-index
        & $cli core install esp32:esp32
        if ($LASTEXITCODE) { throw 'ESP32 core install failed.' }
    }
    $sketch = Join-Path $script:DockIRRoot 'firmware\DockIR'
    $flags = "compiler.cpp.extra_flags=-DDOCKIR_IR_PIN=$($bp.Ir) -DDOCKIR_BTN_PIN=$($bp.Btn) -DDOCKIR_RGB_PIN=$($bp.Rgb)"
    Write-Host "Building firmware for $Board and uploading to $Port..." -ForegroundColor Cyan
    & $cli compile --fqbn $bp.Fqbn --build-property $flags --upload -p $Port $sketch
    if ($LASTEXITCODE) { throw "Build or upload failed. If the upload step failed, hold the board's button while plugging it in (download mode) and try again." }
}
