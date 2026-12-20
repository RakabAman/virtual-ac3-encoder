param(
    [switch]$Quiet     # start in tray only, no settings window (used for auto-start)
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# Where is this program? (works as .ps1 and when converted to .exe)
$IsScript = $false
$SelfPath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
try {
    $scriptFile = $MyInvocation.MyCommand.Path
    if ($scriptFile -and ($scriptFile -like '*.ps1') -and (Test-Path -LiteralPath $scriptFile -PathType Leaf)) {
        $IsScript = $true
        $SelfPath = $scriptFile
    }
} catch {}
$SelfDir = Split-Path -Parent $SelfPath
$SettingsPath = Join-Path $SelfDir 'ac3-switcher.json'
$SwitcherLog  = Join-Path $SelfDir 'ac3-switcher.log'
# $AppDir / $Engine / $Conf = the ENGINE folder; resolved below (may differ from $SelfDir)
$AppDir = $SelfDir
$Engine = Join-Path $AppDir 'engine.exe'
$Conf   = Join-Path $AppDir 'virtual-ac3-encoder.conf'
$AutoText = 'Auto (first S/PDIF optical output)'

$ModeItems = @('Dolby Digital 5.1 (ac3)', 'DTS 5.1 (dts)', 'PCM stereo 2.0 (pcm)')
$DtsItems  = @('full (1536 kbps)', 'half (768 kbps)')
$LatItems  = @(
    'extreme - lowest latency (~3 ms DTS / ~5 ms AC3)',
    'fast - gaming (~5 ms DTS / ~10 ms AC3)',
    'balanced - recommended (~10 ms DTS / ~16 ms AC3)',
    'safe - high compatibility (~16 ms DTS / ~21 ms AC3)',
    'relaxed - maximum safety against dropouts (~32 ms)'
)
$BitrateList = @(192, 224, 256, 320, 384, 448, 512, 576, 640)
$UpmixItems = @('surround', 'off')

function Msg($text, $icon = 'Information') {
    [void][System.Windows.Forms.MessageBox]::Show($text, 'AC3 Encoder Switcher', 'OK', $icon)
}

function Log-Event($text) {
    try {
        if ((Test-Path $SwitcherLog) -and ((Get-Item $SwitcherLog).Length -gt 524288)) {
            Move-Item -LiteralPath $SwitcherLog -Destination "$SwitcherLog.old" -Force -ErrorAction SilentlyContinue
        }
        Add-Content -Path $SwitcherLog -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $text) -ErrorAction SilentlyContinue
    } catch {}
}

function Select-EngineExe {
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = 'Locate engine.exe (Virtual AC3 Encoder)'
    $dlg.Filter = 'engine.exe|engine.exe|Programs (*.exe)|*.exe'
    $dlg.InitialDirectory = $env:LOCALAPPDATA
    if ($dlg.ShowDialog() -eq 'OK') { return $dlg.FileName }
    return ''
}

function Resolve-EngineFolder {
    $cands = @()
    if (Test-Path $SettingsPath) {
        try {
            $raw = Get-Content -Raw -Path $SettingsPath | ConvertFrom-Json
            if ($raw.EnginePath) { $cands += (Split-Path -Parent $raw.EnginePath) }
        } catch {}
    }
    $cands += $SelfDir
    $cands += (Join-Path $env:LOCALAPPDATA 'virtual-ac3-encoder')
    foreach ($c in $cands) {
        if ($c -and (Test-Path (Join-Path $c 'engine.exe'))) { return $c }
    }
    Msg "engine.exe was not found next to this program or in %LOCALAPPDATA%\virtual-ac3-encoder.`n`nPlease locate engine.exe (the Virtual AC3 Encoder engine)." 'Information'
    $p = Select-EngineExe
    if ($p) { return (Split-Path -Parent $p) }
    return ''
}

$engineFolder = Resolve-EngineFolder
if (-not $engineFolder) {
    Msg 'engine.exe was not located - exiting.' 'Error'
    exit 1
}
$AppDir = $engineFolder
$Engine = Join-Path $AppDir 'engine.exe'
$Conf   = Join-Path $AppDir 'virtual-ac3-encoder.conf'

# ---------------------------------------------------------------- helpers
function Invoke-Engine($argString, $timeoutMs = 15000) {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $Engine
        $psi.Arguments = $argString
        $psi.WorkingDirectory = $AppDir
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $tOut = $p.StandardOutput.ReadToEndAsync()
        $tErr = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($timeoutMs)) { try { $p.Kill() } catch {} ; [void]$p.WaitForExit(2000) }
        [void]$tOut.Wait(2000)
        [void]$tErr.Wait(2000)
        return ($tOut.Result + $tErr.Result)
    } catch {
        return "Error running engine.exe: $($_.Exception.Message)"
    }
}

function Get-Devices {
    # Out = ALL render (playback) endpoints, In = capture (recording) endpoints
    $res = @{ Out = @(); In = @() }
    $txt = Invoke-Engine '--list'
    $section = ''
    foreach ($line in ($txt -split "`r?`n")) {
        if ($line -match '^Render')  { $section = 'out'; continue }
        if ($line -match '^Capture') { $section = 'in';  continue }
        if ($line -match '^\s*\[\d+\]\s+(.*)$') {
            $n = $Matches[1]
            $n = $n -replace '\s*\(\d+ch/\d+Hz\)\s*$', ''
            $n = $n -replace '\s*\[SPDIF\]\s*$', ''
            $n = $n.Trim()
            if ($n -eq '') { continue }
            if ($section -eq 'out') { $res.Out += $n }
            elseif ($section -eq 'in') { $res.In += $n }
        }
    }
    return $res
}

function Show-Text($title, $text) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $title
    $f.Size = New-Object System.Drawing.Size(740, 560)
    $f.StartPosition = 'CenterScreen'
    $f.TopMost = $false
    $f.BackColor = $script:Theme.Bg
    $t = New-Object System.Windows.Forms.TextBox
    $t.BackColor = $script:Theme.Card
    $t.ForeColor = $script:Theme.Text
    $t.BorderStyle = 'None'
    $t.Multiline = $true
    $t.ReadOnly = $true
    $t.ScrollBars = 'Both'
    $t.WordWrap = $false
    $t.Dock = 'Fill'
    $t.Font = New-Object System.Drawing.Font('Consolas', 9)
    $t.Text = ($text -replace "`r?`n", "`r`n")
    $f.Controls.Add($t)
    $t.Select(0, 0)
    $f.Add_Shown({ $f.TopMost = $true; $f.TopMost = $false; $f.Activate() })
    [void]$f.ShowDialog()
    $f.Dispose()
}

function Get-Token($text) {
    $s = [string]$text
    if ($s -match '\((\w+)\)$') { return $Matches[1] }
    return ($s -split '\s+')[0]
}

function Select-Token($combo, $token) {
    for ($i = 0; $i -lt $combo.Items.Count; $i++) {
        if ((Get-Token $combo.Items[$i]) -ieq $token) { $combo.SelectedIndex = $i; return }
    }
    [void]$combo.Items.Add($token)
    $combo.SelectedIndex = $combo.Items.Count - 1
}

function Select-Match($combo, $name) {
    if (-not $name) { return $false }
    for ($i = 0; $i -lt $combo.Items.Count; $i++) {
        if (([string]$combo.Items[$i]) -ieq $name) { $combo.SelectedIndex = $i; return $true }
    }
    for ($i = 0; $i -lt $combo.Items.Count; $i++) {
        if (([string]$combo.Items[$i]).IndexOf($name, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $combo.SelectedIndex = $i; return $true }
    }
    return $false
}

function Fill-Combo($combo, $names, $current, $first) {
    $combo.Items.Clear()
    if ($first) { [void]$combo.Items.Add($first) }
    foreach ($n in $names) { [void]$combo.Items.Add($n) }
    if ($current) {
        if (-not (Select-Match $combo $current)) {
            [void]$combo.Items.Add($current)
            $combo.SelectedIndex = $combo.Items.Count - 1
        }
    } elseif ($combo.Items.Count -gt 0) {
        $combo.SelectedIndex = 0
    }
}

# ---------------------------------------------------------------- config read / write
function ConvertTo-EqBandText($bands) {
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    return ((@($bands) | ForEach-Object { ([double]$_).ToString('0.##', $inv) }) -join ',')
}

function ConvertFrom-EqBands($text) {
    $out = @(0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    $parts = @(([string]$text) -split ',')
    if ($parts.Count -ne 10) { return $out }
    for ($i = 0; $i -lt 10; $i++) {
        $d = 0.0
        if ([double]::TryParse($parts[$i].Trim(), [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) {
            $out[$i] = [math]::Max(-12.0, [math]::Min(12.0, $d))
        }
    }
    return $out
}

function Get-Config {
    $c = @{
        In = ''; Out = ''; Spdif = $false; Loopback = $false; Bitrate = 640000; Safe = $null
        Upmix = 'surround'; Mode = 'ac3'; DtsRate = 'full'; Latency = 'balanced'; Extra = @()
        Eq = $false; EqBands = @(0, 0, 0, 0, 0, 0, 0, 0, 0, 0); EqPreamp = 0.0; EqAuto = $true
    }
    if (Test-Path $Conf) {
        foreach ($l in (Get-Content $Conf)) {
            if ($l -match '^\s*$') { continue }
            if ($l -match '^\s*[#;]') { continue }
            if ($l -notmatch '^\s*([A-Za-z0-9_\-]+)\s*=\s*(.*?)\s*$') { continue }
            $k = $Matches[1].ToLower()
            $v = $Matches[2]
            switch ($k) {
                'in'          { $c.In = $v }
                'out'         { $c.Out = $v }
                'out_spdif'   { $c.Spdif = ($v -match '^(1|true|yes|on)$') }
                'loopback'    { $c.Loopback = ($v -match '^(1|true|yes|on)$') }
                'bitrate'     { if ($v -match '^\d+$') { $c.Bitrate = [int]$v } }
                'safe'        { if ($v -match '^\d+$') { $c.Safe = [int]$v } }
                'upmix'       { $c.Upmix = $v.ToLower() }
                'output_mode' { $c.Mode = $v.ToLower() }
                'dts_rate'    { $c.DtsRate = $v.ToLower() }
                'latency'     { $c.Latency = $v.ToLower() }
                'eq'             { $c.Eq = ($v -match '^(1|true|yes|on)$') }
                'eq_auto_preamp' { $c.EqAuto = ($v -match '^(1|true|yes|on)$') }
                'eq_preamp'      { $d = 0.0; if ([double]::TryParse($v, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { $c.EqPreamp = $d } }
                'eq_bands'       { $c.EqBands = ConvertFrom-EqBands $v }
                'in_id'       { }
                'out_id'      { }
                default       { $c.Extra += $l.Trim() }
            }
        }
    }
    return $c
}

function Write-Config($c) {
    if (Test-Path $Conf) {
        $bak = "$Conf.bak"
        if (-not (Test-Path $bak)) { Copy-Item $Conf $bak -ErrorAction SilentlyContinue }
    }
    $new = New-Object System.Collections.ArrayList
    [void]$new.Add('# Virtual AC3 Encoder configuration. Written by AC3 Encoder Switcher (original saved as .conf.bak).')
    [void]$new.Add('# Restart the engine after editing by hand.')
    [void]$new.Add('')
    if ($c.In) { [void]$new.Add("in=$($c.In)") }
    if ($c.Out) { [void]$new.Add("out=$($c.Out)") } else { [void]$new.Add('out_spdif=1') }
    [void]$new.Add("loopback=$(if ($c.Loopback) { 1 } else { 0 })")
    [void]$new.Add("output_mode=$($c.Mode)")
    [void]$new.Add("bitrate=$($c.Bitrate)")
    [void]$new.Add("dts_rate=$($c.DtsRate)")
    [void]$new.Add("upmix=$($c.Upmix)")
    [void]$new.Add("latency=$($c.Latency)")
    if ($c.Safe) { [void]$new.Add("safe=$($c.Safe)") }
    $eqInv = [System.Globalization.CultureInfo]::InvariantCulture
    $eqFlat = (@(@($c.EqBands) | Where-Object { [math]::Abs([double]$_) -ge 0.05 }).Count -eq 0)
    if ($c.Eq -or (-not $eqFlat) -or ([math]::Abs([double]$c.EqPreamp) -ge 0.05)) {
        [void]$new.Add("eq=$(if ($c.Eq) { 1 } else { 0 })")
        [void]$new.Add("eq_bands=$(ConvertTo-EqBandText $c.EqBands)")
        [void]$new.Add("eq_preamp=$(([double]$c.EqPreamp).ToString('0.##', $eqInv))")
        [void]$new.Add("eq_auto_preamp=$(if ($c.EqAuto) { 1 } else { 0 })")
    }
    foreach ($x in $c.Extra) { [void]$new.Add($x) }
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllLines($Conf, [string[]]$new.ToArray(), $enc)
}

# ---------------------------------------------------------------- problem detection
$script:Mon = @{
    LogPath = ''; LogHint = ''; Pos = 0; WasRunning = $null; LastErr = $null; CrashArmed = $false
    Reported = @{}; Suppress = (Get-Date).AddSeconds(12); Healthy = $true
    LastEnsure = [datetime]::MinValue; DownTicks = 0; StartupDone = $false
    LastTick = $null; ResumeAt = $null; Tick = 0; Switched = $false; OutPresent = $null
    LastAuto = [datetime]::MinValue; StallHist = @(); ModuleWarned = $false
}

$ErrorRules = @(
    @{ Pat = '0x88890008|does not support'
       Title = 'The output device does not accept the Dolby Digital / DTS stream'
       Fix = "The selected Output ({OUT}) refused the compressed audio stream.`r`n" +
             "1. In the Output dropdown pick your TV/receiver HDMI entry or an optical (S/PDIF) output - NOT 'Speakers'.`r`n" +
             "2. Windows Sound -> that device -> Properties -> Advanced / Supported Formats: enable Dolby Digital (and DTS if you use it).`r`n" +
             "3. Make sure the TV/receiver is on and accepts Dolby Digital. If you chose DTS mode, the device may not support DTS at all - switch Output mode back to Dolby Digital.`r`n" +
             "Use 'Test AC3/DTS outputs' to see which devices qualify." },
    @{ Pat = '0x8889000a|device in use|already in use'
       Title = 'The output device is in use by something else'
       Fix = "Another program or another copy of the engine is holding the output device.`r`n" +
             "Close extra engine.exe copies (Task Manager), the Control Center, and any app using the TV in exclusive mode, then press 'Save & Start'." },
    @{ Pat = '0x88890004|invalidated'
       Title = 'The output device disappeared or changed'
       Fix = "The TV/receiver was switched off, its HDMI input changed, or the display was disconnected.`r`n" +
             "Turn it on / reconnect it, then press 'Save & Start'." },
    @{ Pat = '0x8889000e|exclusive mode not allowed'
       Title = 'Windows does not allow exclusive mode on the output'
       Fix = "Windows Sound -> the output device -> Properties -> Advanced -> tick 'Allow applications to take exclusive control', then restart the engine." },
    @{ Pat = 'not found|no such device|could not (find|open)|cannot (find|open)'
       Title = 'A device named in the config was not found'
       Fix = "The Input or Output device in the config is not present (a TV only appears while it is on and connected).`r`n" +
             "Press 'Refresh devices', re-select Input and Output, then Save." },
    @{ Pat = '\b(error|failed|failure|exception)\b'
       Title = 'The engine reported an error'
       Fix = "See the engine message below. Press 'Test configuration' for a full diagnostic run." }
)

function Analyze-Text($text) {
    $res = @()
    $cfg = Get-Config
    $outName = $(if ($cfg.Out) { $cfg.Out } else { 'Auto S/PDIF' })
    foreach ($line in ($text -split "`r?`n")) {
        $l = $line.Trim()
        if ($l -eq '') { continue }
        foreach ($r in $ErrorRules) {
            if ($l -match $r.Pat) {
                $res += @{ Title = $r.Title; Fix = $r.Fix.Replace('{OUT}', $outName); Raw = $l; Time = (Get-Date) }
                break
            }
        }
    }
    return $res
}

function Find-EngineLog {
    $m = $script:Mon
    if ($m.LogHint -and (Test-Path $m.LogHint)) { return $m.LogHint }
    try {
        $cl = Get-CimInstance Win32_Process -Filter "Name='engine.exe'" -ErrorAction SilentlyContinue |
              ForEach-Object { $_.CommandLine } | Where-Object { $_ -match '--log' } | Select-Object -First 1
        if ($cl -and ($cl -match '--log\s+"([^"]+)"' -or $cl -match '--log\s+(\S+)')) {
            if (Test-Path $Matches[1]) { $m.LogHint = $Matches[1]; return $m.LogHint }
        }
    } catch {}
    $dirs = @($AppDir, (Join-Path $env:LOCALAPPDATA 'virtual-ac3-encoder')) | Select-Object -Unique | Where-Object { Test-Path $_ }
    $files = @()
    foreach ($d in $dirs) { $files += @(Get-ChildItem -Path $d -Filter '*.log' -File -ErrorAction SilentlyContinue) }
    if ($files.Count -gt 0) { return ($files | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName }
    return ''
}

function Read-LogRange($path, $pos, $maxBytes) {
    # returns @{ Text; Length }
    $fs = $null
    try {
        $fs = New-Object System.IO.FileStream($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $len = $fs.Length
        if ($pos -lt 0 -or $pos -gt $len) { $pos = 0 }
        if (($len - $pos) -gt $maxBytes) { $pos = $len - $maxBytes }
        [void]$fs.Seek($pos, [System.IO.SeekOrigin]::Begin)
        $buf = New-Object byte[] ($len - $pos)
        $n = $fs.Read($buf, 0, $buf.Length)
        return @{ Text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $n); Length = $len }
    } catch {
        return @{ Text = ''; Length = $pos }
    } finally {
        if ($fs) { $fs.Dispose() }
    }
}

function Read-NewLog {
    $m = $script:Mon
    $path = Find-EngineLog
    if (-not $path) { return '' }
    if ($m.LogPath -eq '') {
        # first sight: ignore history
        $m.LogPath = $path
        $r = Read-LogRange $path 0 1
        $m.Pos = $r.Length
        return ''
    }
    if ($path -ne $m.LogPath) { $m.LogPath = $path; $m.Pos = 0 }
    $r = Read-LogRange $path $m.Pos 65536
    $m.Pos = $r.Length
    return $r.Text
}

function Read-LogTail($lines) {
    $path = Find-EngineLog
    if (-not $path) { return $null }
    $r = Read-LogRange $path 0 32768
    $all = @($r.Text -split "`r?`n" | Where-Object { $_ -ne '' })
    if ($all.Count -gt $lines) { $all = $all[($all.Count - $lines)..($all.Count - 1)] }
    return @{ Path = $path; Lines = $all }
}

function Show-ErrorDetails($err) {
    if (-not $err) { $err = $script:Mon.LastErr }
    $cfg = Get-Config
    $L = New-Object System.Collections.ArrayList
    if ($err) {
        [void]$L.Add("WHAT HAPPENED")
        [void]$L.Add("  $($err.Title)")
        [void]$L.Add("")
        [void]$L.Add("HOW TO FIX")
        foreach ($x in ($err.Fix -split "`r?`n")) { [void]$L.Add("  $x") }
        [void]$L.Add("")
        if ($err.Raw) {
            [void]$L.Add("ENGINE MESSAGE")
            [void]$L.Add("  $($err.Raw)")
            [void]$L.Add("")
        }
    } else {
        [void]$L.Add("No problem has been recorded since the tray icon started.")
        [void]$L.Add("")
    }
    $running = (Get-EngineProcs).Count -gt 0
    [void]$L.Add("ENGINE PROCESS : " + $(if ($running) { 'running' } else { 'NOT running' }))
    [void]$L.Add("INPUT          : $($cfg.In)   (loopback=$($cfg.Loopback))")
    [void]$L.Add("OUTPUT         : " + $(if ($cfg.Out) { $cfg.Out } else { 'Auto S/PDIF' }))
    [void]$L.Add("MODE           : $($cfg.Mode)")
    [void]$L.Add("")
    $tail = Read-LogTail 25
    if ($tail) {
        [void]$L.Add("LAST LOG LINES ($($tail.Path))")
        foreach ($x in $tail.Lines) { [void]$L.Add("  $x") }
    } else {
        [void]$L.Add("(No engine log file found. Use 'Test configuration' to see the engine's own messages.)")
    }
    Show-Text 'Audio engine problem details' ($L -join "`r`n")
}

function Verify-AfterRestart {
    # returns $null if OK, else an error hashtable
    Start-Sleep -Seconds 3
    $text = Read-NewLog
    $found = @()
    if ($text) { $found = @(Analyze-Text $text) }
    if ($found.Count -gt 0) { return $found[$found.Count - 1] }
    if ((Get-EngineProcs).Count -eq 0) {
        return @{ Title = 'Audio engine stopped working'; Raw = ''; Time = (Get-Date)
                  Fix = "The engine is not running after the restart.`r`nPress 'Test configuration' to run it once and see the exact error." }
    }
    return $null
}

function Get-SupervisorProcs {
    @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object { ($_.Name -match '^(wscript|cscript)\.exe$') -and ($_.CommandLine -match 'supervisor') })
}

function Test-Config {
    # Stops engine + supervisor, runs the engine once for ~6 s capturing its own output, restores.
    $script:Mon.Suppress = (Get-Date).AddSeconds(40)
    $sup = Get-SupervisorProcs
    $supCmd = ''
    foreach ($sp in $sup) { if (-not $supCmd) { $supCmd = $sp.CommandLine }; Stop-Process -Id $sp.ProcessId -Force -ErrorAction SilentlyContinue }
    Get-EngineProcs | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 1200

    $out = Invoke-Engine '--duration 6' 20000
    $found = @(Analyze-Text $out)

    # restore
    $restored = $false
    if ($supCmd) {
        try {
            if ($supCmd -match '^\s*"([^"]+)"\s*(.*)$') { Start-Process -FilePath $Matches[1] -ArgumentList $Matches[2] -WindowStyle Hidden; $restored = $true }
            elseif ($supCmd -match '^\s*(\S+)\s*(.*)$') { Start-Process -FilePath $Matches[1] -ArgumentList $Matches[2] -WindowStyle Hidden; $restored = $true }
        } catch {}
    }
    if (-not $restored) { Ensure-EngineRunning }

    $L = New-Object System.Collections.ArrayList
    if ($found.Count -gt 0) {
        $seen = @{}
        foreach ($e in $found) {
            if ($seen.ContainsKey($e.Title)) { continue }
            $seen[$e.Title] = $true
            [void]$L.Add("PROBLEM: $($e.Title)")
            [void]$L.Add("")
            [void]$L.Add("HOW TO FIX:")
            foreach ($x in ($e.Fix -split "`r?`n")) { [void]$L.Add("  $x") }
            [void]$L.Add("")
            [void]$L.Add("ENGINE SAID: $($e.Raw)")
            [void]$L.Add("")
        }
    } else {
        [void]$L.Add("No errors detected. The engine started and ran for about 6 seconds with the current config.")
        [void]$L.Add("")
    }
    if ($out -match 'capture:\s*2\s*ch') {
        [void]$L.Add("NOTE: the input is only 2 channels (stereo). Upmix will create synthetic 5.1.")
        [void]$L.Add("      For real 5.1 set CABLE Input to 5.1 in Windows (Sound -> Configure) and play 5.1 content.")
        [void]$L.Add("")
    }
    [void]$L.Add("---- full engine output ----")
    [void]$L.Add($out.Trim())
    return ($L -join "`r`n")
}

# ---------------------------------------------------------------- startup / supervisor / control center
$StartupPattern = 'supervisor\.vbs|virtual-ac3-encoder|' + [regex]::Escape($AppDir)
$TrayLnkName = 'AC3 Encoder Switcher (tray).lnk'

function ConvertTo-Hash($o) {
    if ($null -eq $o) { return $null }
    if ($o -is [System.Management.Automation.PSCustomObject]) {
        $h = @{}
        foreach ($pr in $o.PSObject.Properties) { $h[$pr.Name] = ConvertTo-Hash $pr.Value }
        return $h
    }
    if ($o -is [System.Array]) { return @($o | ForEach-Object { ConvertTo-Hash $_ }) }
    return $o
}

function Get-DefaultSettings {
    return @{
        Supervise = $null; EnginePath = $Engine
        AutoSwitch = $true; SwitchComms = $true; SwitchRecording = $false; RestoreOnStop = $true
        AutoRecover = $true; StallDetect = $false; UserStopped = $false
        PairMap = @{}
        Saved = @{ Active = $false; PlayId = ''; PlayCommId = ''; RecId = ''; RecCommId = ''; ChangedComm = $false; ChangedRec = $false; ChangedRecComm = $false }
        Profiles = @()
    }
}

function Save-Settings($set) {
    try {
        $o = [ordered]@{
            Supervise = [bool]$set.Supervise
            EnginePath = $Engine
            AutoSwitch = [bool]$set.AutoSwitch
            SwitchComms = [bool]$set.SwitchComms
            SwitchRecording = [bool]$set.SwitchRecording
            RestoreOnStop = [bool]$set.RestoreOnStop
            AutoRecover = [bool]$set.AutoRecover
            StallDetect = [bool]$set.StallDetect
            UserStopped = [bool]$set.UserStopped
            PairMap = $set.PairMap
            Saved = $set.Saved
            Profiles = @($set.Profiles)
        }
        [System.IO.File]::WriteAllText($SettingsPath, ($o | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
}

function Get-Settings {
    $d = Get-DefaultSettings
    if (Test-Path $SettingsPath) {
        try {
            $j = ConvertTo-Hash (Get-Content -Raw -Path $SettingsPath | ConvertFrom-Json)
            foreach ($k in @($j.Keys)) {
                if ($k -eq 'Saved') { foreach ($sk in @($j.Saved.Keys)) { $d.Saved[$sk] = $j.Saved[$sk] } }
                elseif ($k -eq 'PairMap') { if ($j.PairMap -is [hashtable]) { $d.PairMap = $j.PairMap } }
                elseif ($k -eq 'Profiles') { $d.Profiles = @($j.Profiles) }
                else { $d[$k] = $j[$k] }
            }
        } catch {}
    }
    if ($null -eq $d.Supervise) {
        # first run: supervision is ON if a supervisor is already running
        $d.Supervise = ((Get-SupervisorProcs).Count -gt 0)
        Save-Settings $d
    }
    return $d
}

function Update-Settings([scriptblock]$change) {
    $s = Get-Settings
    & $change $s
    Save-Settings $s
    $script:Settings = $s
    return $s
}

function Find-Supervisor {
    foreach ($c in @((Join-Path $AppDir 'supervisor.vbs'))) { if (Test-Path $c) { return $c } }
    $f = Get-ChildItem -Path $AppDir -Filter '*supervisor*.vbs' -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($f) { return $f.FullName }
    foreach ($sp in (Get-SupervisorProcs)) {
        if ($sp.CommandLine -match '"([^"]*supervisor[^"]*\.vbs)"' -and (Test-Path $Matches[1])) { return $Matches[1] }
    }
    return ''
}

function Start-Supervisor {
    $sf = Find-Supervisor
    if (-not $sf) { return $false }
    Start-Process -FilePath 'wscript.exe' -ArgumentList "`"$sf`"" -WorkingDirectory (Split-Path $sf) -WindowStyle Hidden
    return $true
}

function Stop-Supervisors {
    foreach ($sp in (Get-SupervisorProcs)) { Stop-Process -Id $sp.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Start-EngineDirect {
    Start-Process -FilePath $Engine -ArgumentList "--hidden --log `"$AppDir\ac3-engine.log`"" -WorkingDirectory $AppDir -WindowStyle Hidden
}

function Ensure-EngineRunning {
    $sf = Find-Supervisor
    if ($script:Settings.Supervise -and $sf) {
        if ((Get-SupervisorProcs).Count -eq 0) { [void](Start-Supervisor) }
    } elseif ((Get-EngineProcs).Count -eq 0) {
        Start-EngineDirect
    }
}

function Get-StartupEntries {
    $list = @()
    $ws = New-Object -ComObject WScript.Shell
    foreach ($dir in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))) {
        if (-not $dir -or -not (Test-Path $dir)) { continue }
        foreach ($fi in @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue)) {
            if ($fi.Name -eq $TrayLnkName) { continue }
            $cmd = $fi.Name
            if ($fi.Extension -ieq '.lnk') {
                try { $sc = $ws.CreateShortcut($fi.FullName); $cmd = "$($sc.TargetPath) $($sc.Arguments)" } catch {}
            }
            if ($cmd -match $StartupPattern) {
                $list += @{ Kind = 'lnk'; Id = $fi.FullName; Path = ''; Name = $fi.Name; Display = "Startup folder: $($fi.Name)"; Cmd = $cmd }
            }
        }
    }
    foreach ($rk in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run')) {
        try {
            $props = Get-ItemProperty -Path $rk -ErrorAction Stop
            foreach ($pr in $props.PSObject.Properties) {
                if ($pr.Name -like 'PS*') { continue }
                if (([string]$pr.Value) -match $StartupPattern) {
                    $list += @{ Kind = 'run'; Id = "$rk|$($pr.Name)"; Path = $rk; Name = $pr.Name; Display = "Registry Run entry: $($pr.Name)"; Cmd = [string]$pr.Value }
                }
            }
        } catch {}
    }
    try {
        foreach ($t in @(Get-ScheduledTask -ErrorAction Stop)) {
            $a = (@($t.Actions) | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' '
            if ($a -match $StartupPattern) {
                $list += @{ Kind = 'task'; Id = "$($t.TaskPath)$($t.TaskName)"; Path = $t.TaskPath; Name = $t.TaskName; Display = "Scheduled task: $($t.TaskName)"; Cmd = $a }
            }
        }
    } catch {}
    return $list
}

function Remove-StartupEntry($e) {
    try {
        switch ($e.Kind) {
            'lnk'  { Remove-Item -LiteralPath $e.Id -Force -ErrorAction Stop }
            'run'  { Remove-ItemProperty -Path $e.Path -Name $e.Name -ErrorAction Stop }
            'task' { Unregister-ScheduledTask -TaskName $e.Name -TaskPath $e.Path -Confirm:$false -ErrorAction Stop }
        }
        return "Removed: $($e.Display)"
    } catch {
        return "COULD NOT remove: $($e.Display) - $($_.Exception.Message) (run the switcher as administrator or remove it by hand)"
    }
}

function Get-StartupInfo {
    $trayLnk = Join-Path ([Environment]::GetFolderPath('Startup')) $TrayLnkName
    return @{
        TrayShortcut  = (Test-Path $trayLnk)
        Entries       = @(Get-StartupEntries)
        SupFile       = (Find-Supervisor)
        SupRunning    = ((Get-SupervisorProcs).Count -gt 0)
        EngineRunning = ((Get-EngineProcs).Count -gt 0)
    }
}

function Format-StartupInfo($i) {
    $L = New-Object System.Collections.ArrayList
    [void]$L.Add("Engine process        : " + $(if ($i.EngineRunning) { 'running' } else { 'not running' }))
    [void]$L.Add("Supervisor script     : " + $(if ($i.SupFile) { $i.SupFile } else { 'supervisor.vbs not found in this folder' }))
    [void]$L.Add("Supervisor running    : " + $(if ($i.SupRunning) { 'yes' } else { 'no' }))
    [void]$L.Add("Tray starts at logon  : " + $(if ($i.TrayShortcut) { 'yes' } else { 'no' }))
    [void]$L.Add("")
    if ($i.Entries.Count -gt 0) {
        [void]$L.Add("Engine auto-start entries found (the engine's own installer):")
        foreach ($e in $i.Entries) { [void]$L.Add("  - " + $e.Display) }
    } else {
        [void]$L.Add("No engine auto-start entries found outside this app.")
    }
    return ($L -join "`r`n")
}

function Apply-StartupOptions($wantStartup, $wantSupervise) {
    $log = New-Object System.Collections.ArrayList
    $startupDir = [Environment]::GetFolderPath('Startup')
    $trayLnk = Join-Path $startupDir $TrayLnkName
    $entries = @(Get-StartupEntries)

    foreach ($e in $entries) { [void]$log.Add((Remove-StartupEntry $e)) }

    if ($wantStartup) {
        try {
            $ws = New-Object -ComObject WScript.Shell
            $sc = $ws.CreateShortcut($trayLnk)
            if ($IsScript) {
                $sc.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
                $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$SelfPath`" -Quiet"
                $sc.IconLocation = "$env:SystemRoot\System32\mmres.dll,0"
            } else {
                $sc.TargetPath = $SelfPath
                $sc.Arguments = '-Quiet'
                $sc.IconLocation = "$SelfPath,0"
            }
            $sc.WorkingDirectory = $SelfDir
            $sc.Save()
            [void]$log.Add('Run at startup: ON - the tray icon starts at logon and starts the engine' + $(if ($wantSupervise) { ' (with the supervisor).' } else { ' (without the supervisor).' }))
        } catch { [void]$log.Add("Could not create the startup shortcut: $($_.Exception.Message)") }
    } else {
        if (Test-Path $trayLnk) { Remove-Item -LiteralPath $trayLnk -Force -ErrorAction SilentlyContinue; [void]$log.Add('Removed the tray startup shortcut.') }
        [void]$log.Add('Run at startup: OFF - nothing starts automatically at logon.')
    }

    $script:Settings.Supervise = [bool]$wantSupervise
    Save-Settings $script:Settings
    $script:Mon.Suppress = (Get-Date).AddSeconds(20)

    if ($wantSupervise) {
        if (Find-Supervisor) {
            if ((Get-SupervisorProcs).Count -eq 0) { [void](Start-Supervisor); [void]$log.Add('Supervisor ON - supervisor.vbs started; it will restart the engine if it stops.') }
            else { [void]$log.Add('Supervisor ON - supervisor.vbs is already running.') }
        } else {
            [void]$log.Add('Supervisor ON - supervisor.vbs was not found in this folder, so the tray icon will restart the engine itself if it stops.')
        }
    } else {
        Stop-Supervisors
        [void]$log.Add('Supervisor OFF - supervisor stopped. The engine will NOT be restarted automatically (you will only get a notification).')
    }
    return ($log -join "`r`n")
}

function Find-ControlCenter {
    $c = Join-Path $AppDir 'control_center.exe'
    if (Test-Path $c) { return $c }
    $f = Get-ChildItem -Path $AppDir -Filter '*control*center*.exe' -File -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($f) { return $f.FullName }
    return ''
}

function Open-ControlCenter {
    $c = Find-ControlCenter
    if (-not $c) {
        Msg "control_center.exe was not found in:`n$AppDir`n`n(If your antivirus removed or quarantined it, restore it or add an exclusion.)" 'Warning'
        return
    }
    try { Start-Process -FilePath $c -WorkingDirectory (Split-Path $c) }
    catch { Msg "Could not start the Control Center:`n$($_.Exception.Message)" 'Error' }
}

$script:Settings = Get-Settings

# ---------------------------------------------------------------- audio devices (AudioDeviceCmdlets)
$script:AudioReady = $false
$script:AudioErr = ''
$script:AudioTried = $null
$script:AudioCache = @{ List = @(); Time = [datetime]::MinValue }
$script:TargetCache = @{ Key = ''; Dev = $null; Time = [datetime]::MinValue }
$script:MeterReady = $false
$script:MeterErr = ''

function Initialize-AudioModule([switch]$Force) {
    if ($script:AudioReady) { return $true }
    # do not retry a failed load more than every 2 minutes (it is slow and would freeze the tray menu)
    if ((-not $Force) -and $script:AudioTried -and (((Get-Date) - $script:AudioTried).TotalSeconds -lt 120)) { return $false }
    $script:AudioTried = Get-Date
    try {
        if (-not (Get-Command Get-AudioDevice -ErrorAction SilentlyContinue)) {
            $dll = $null
            foreach ($d in @($SelfDir, $AppDir)) {
                $c = Join-Path $d 'AudioDeviceCmdlets.dll'
                if (Test-Path $c) { $dll = $c; break }
            }
            if ($dll) {
                try { Unblock-File -LiteralPath $dll -ErrorAction SilentlyContinue } catch {}
                Import-Module -Name $dll -ErrorAction Stop
            } elseif (Get-Module -ListAvailable -Name AudioDeviceCmdlets) {
                Import-Module AudioDeviceCmdlets -ErrorAction Stop
            }
        }
    } catch { $script:AudioErr = $_.Exception.Message }
    $script:AudioReady = [bool](Get-Command Get-AudioDevice -ErrorAction SilentlyContinue)
    if ($script:AudioReady) { $script:AudioTried = $null; Log-Event 'Audio module loaded.' }
    return $script:AudioReady
}

function Install-AudioModule {
    try {
        try { [void](Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser -ErrorAction SilentlyContinue) } catch {}
        Install-Module -Name AudioDeviceCmdlets -Scope CurrentUser -Force -AllowClobber -Confirm:$false -ErrorAction Stop
        Log-Event 'AudioDeviceCmdlets installed from the PowerShell Gallery.'
        return 'Installed.'
    } catch {
        Log-Event "AudioDeviceCmdlets install failed: $($_.Exception.Message)"
        return "Install failed: $($_.Exception.Message)"
    }
}

function Offer-AudioModule {
    # returns $true if the module is (now) available
    if (Initialize-AudioModule -Force) { return $true }
    $q = "Switching Windows' default audio devices needs the AudioDeviceCmdlets module.`n`n" +
         "Either copy AudioDeviceCmdlets.dll into this folder:`n$SelfDir`n(then reopen this window), or install it now from the PowerShell Gallery for the current user (needs internet, no admin).`n`nInstall it now?"
    $ans = [System.Windows.Forms.MessageBox]::Show($q, 'AC3 Encoder Switcher', 'YesNo', 'Question')
    if ($ans -ne 'Yes') { return $false }
    $r = Install-AudioModule
    $script:AudioReady = $false
    $ok = Initialize-AudioModule -Force
    if (-not $ok) { Msg "$r`n`nYou can also copy AudioDeviceCmdlets.dll into:`n$SelfDir" 'Warning' }
    return $ok
}

function Get-AudioList([switch]$Fresh) {
    if (-not (Initialize-AudioModule)) { return @() }
    $c = $script:AudioCache
    if ((-not $Fresh) -and (((Get-Date) - $c.Time).TotalSeconds -lt 20)) { return $c.List }
    try {
        $c.List = @(Get-AudioDevice -List)
        $c.Time = Get-Date
    } catch { Log-Event "Get-AudioDevice failed: $($_.Exception.Message)" }
    return $c.List
}

function Find-AudioDevice($list, $type, $name) {
    if (-not $name) { return $null }
    $items = @($list | Where-Object { ([string]$_.Type) -ieq $type })
    foreach ($d in $items) { if (([string]$d.Name) -ieq $name) { return $d } }
    foreach ($d in $items) { if (([string]$d.Name).IndexOf($name, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $d } }
    return $null
}

function Test-IsCable($name) {
    return (([string]$name) -match '^CABLE|VB-Audio|Virtual Audio Cable')
}

function Get-CurrentDefaults([switch]$Cached) {
    $list = $(if ($Cached) { Get-AudioList } else { Get-AudioList -Fresh })
    $r = @{ PlayId = ''; PlayName = ''; PlayCommId = ''; PlayCommName = ''; RecId = ''; RecName = ''; RecCommId = ''; RecCommName = '' }
    foreach ($d in $list) {
        $t = [string]$d.Type
        if ($t -ieq 'Playback') {
            if ($d.Default) { $r.PlayId = [string]$d.ID; $r.PlayName = [string]$d.Name }
            if ($d.DefaultCommunication) { $r.PlayCommId = [string]$d.ID; $r.PlayCommName = [string]$d.Name }
        } elseif ($t -ieq 'Recording') {
            if ($d.Default) { $r.RecId = [string]$d.ID; $r.RecName = [string]$d.Name }
            if ($d.DefaultCommunication) { $r.RecCommId = [string]$d.ID; $r.RecCommName = [string]$d.Name }
        }
    }
    return $r
}

function Set-DefaultDevice($id, $role) {
    # role: both | default | comm.  Returns 'ok' | 'fallback' | 'fail'
    try {
        switch ($role) {
            'both'    { [void](Set-AudioDevice -ID $id) }
            'default' { [void](Set-AudioDevice -ID $id -DefaultOnly) }
            'comm'    { [void](Set-AudioDevice -ID $id -CommunicationOnly) }
        }
        return 'ok'
    } catch {
        try { [void](Set-AudioDevice -ID $id); Log-Event "Set-AudioDevice -$role not supported, set both roles instead."; return 'fallback' }
        catch { Log-Event "Set-AudioDevice failed: $($_.Exception.Message)"; return 'fail' }
    }
}

function Get-PlaybackNames {
    if (Initialize-AudioModule) {
        return @((Get-AudioList) | Where-Object { ([string]$_.Type) -ieq 'Playback' } | ForEach-Object { [string]$_.Name })
    }
    return @((Get-Devices).Out)
}

function Get-PairedPlayback($recName, $playNames) {
    # Which playback endpoint feeds this recording endpoint? Virtual cables pair by name.
    if (-not $recName) { return '' }
    foreach ($n in $playNames) { if ($n -ieq $recName) { return $n } }          # VAC: "Line 1" / "Line 1"
    $t = $recName -replace '\bOutput\b', 'Input'
    $t = $t -replace '\bOut\b', 'In'                                               # VB-Cable: Output->Input, Out 16ch -> In 16ch
    foreach ($n in $playNames) { if ($n -ieq $t) { return $n } }
    return ''
}

function Get-TargetPlaybackName($cfg, $set) {
    if ($cfg.Loopback) { return [string]$cfg.In }
    if ($set.PairMap -and $set.PairMap.ContainsKey($cfg.In) -and $set.PairMap[$cfg.In]) { return [string]$set.PairMap[$cfg.In] }
    return (Get-PairedPlayback $cfg.In (Get-PlaybackNames))
}

function Get-TargetPlaybackDevice {
    $cfg = Get-Config
    $set = $script:Settings
    $key = "$($cfg.Loopback)|$($cfg.In)"
    $c = $script:TargetCache
    if (($c.Key -eq $key) -and $c.Dev -and (((Get-Date) - $c.Time).TotalSeconds -lt 30)) { return $c.Dev }
    $name = Get-TargetPlaybackName $cfg $set
    $dev = Find-AudioDevice (Get-AudioList) 'Playback' $name
    $c.Key = $key; $c.Dev = $dev; $c.Time = Get-Date
    return $dev
}

function Switch-ToCable($reason) {
    try {
        $set = Get-Settings
        if (-not $set.AutoSwitch) { return 'Auto-switch is off.' }
        if (-not (Initialize-AudioModule)) { Log-Event 'Switch skipped: audio module not available.'; return 'Audio module not available.' }
        $cfg = Get-Config
        $list = Get-AudioList -Fresh
        $targetName = Get-TargetPlaybackName $cfg $set
        if (-not $targetName) { Log-Event 'Switch skipped: no playback endpoint known for the selected input.'; return 'No playback endpoint known for the selected input (choose one on the Devices tab).' }
        $play = Find-AudioDevice $list 'Playback' $targetName
        if (-not $play) { Log-Event "Switch skipped: playback device not found: $targetName"; return "Playback device not found: $targetName" }

        $cur = Get-CurrentDefaults
        $sv = $set.Saved
        if (-not $sv.Active) {
            $sv.PlayId = ''; $sv.PlayCommId = ''; $sv.RecId = ''; $sv.RecCommId = ''
            $sv.ChangedComm = $false; $sv.ChangedRec = $false; $sv.ChangedRecComm = $false
            if ($cur.PlayId -and ($cur.PlayId -ne [string]$play.ID) -and -not (Test-IsCable $cur.PlayName)) { $sv.PlayId = $cur.PlayId }
            if ($cur.PlayCommId -and ($cur.PlayCommId -ne [string]$play.ID) -and -not (Test-IsCable $cur.PlayCommName)) { $sv.PlayCommId = $cur.PlayCommId }
        }

        $msgs = @()
        if ($cur.PlayId -ne [string]$play.ID) {
            [void](Set-DefaultDevice ([string]$play.ID) 'default')
            $msgs += "playback -> $($play.Name)"
        }
        if ($set.SwitchComms -and ($cur.PlayCommId -ne [string]$play.ID)) {
            [void](Set-DefaultDevice ([string]$play.ID) 'comm')
            $sv.ChangedComm = $true
            $msgs += 'communications playback -> cable'
        }

        if ($set.SwitchRecording -and (-not $cfg.Loopback)) {
            $rec = Find-AudioDevice $list 'Recording' $cfg.In
            if ($rec) {
                if (-not $sv.Active) {
                    if ($cur.RecId -and ($cur.RecId -ne [string]$rec.ID) -and -not (Test-IsCable $cur.RecName)) { $sv.RecId = $cur.RecId }
                    if ($cur.RecCommId -and ($cur.RecCommId -ne [string]$rec.ID) -and -not (Test-IsCable $cur.RecCommName)) { $sv.RecCommId = $cur.RecCommId }
                }
                if ($cur.RecId -ne [string]$rec.ID) { [void](Set-DefaultDevice ([string]$rec.ID) 'default'); $sv.ChangedRec = $true; $msgs += "recording -> $($rec.Name)" }
                if ($set.SwitchComms -and ($cur.RecCommId -ne [string]$rec.ID)) { [void](Set-DefaultDevice ([string]$rec.ID) 'comm'); $sv.ChangedRecComm = $true }
            } else { Log-Event "Recording device not found: $($cfg.In)" }
        }

        $sv.Active = $true
        Save-Settings $set
        $script:Settings = $set
        $txt = if ($msgs.Count -gt 0) { $msgs -join '; ' } else { 'already on the cable' }
        Log-Event "Switched default devices ($reason): $txt"
        return "Switched: $txt"
    } catch {
        Log-Event "Switch-ToCable error: $($_.Exception.Message)"
        return "Error: $($_.Exception.Message)"
    }
}

function Restore-Defaults($reason) {
    try {
        $set = Get-Settings
        $sv = $set.Saved
        if (-not $sv.Active) { return 'Nothing to restore.' }
        if (-not (Initialize-AudioModule)) { return 'Audio module not available.' }
        $list = Get-AudioList -Fresh
        $ids = @($list | ForEach-Object { [string]$_.ID })
        $msgs = @()
        if ($sv.PlayId) {
            if ($ids -contains $sv.PlayId) { [void](Set-DefaultDevice $sv.PlayId 'default'); $msgs += 'playback restored' }
            else { Log-Event 'Previous playback device is no longer present.' }
        }
        if ($sv.ChangedComm -and $sv.PlayCommId) {
            if ($ids -contains $sv.PlayCommId) { [void](Set-DefaultDevice $sv.PlayCommId 'comm'); $msgs += 'communications playback restored' }
        }
        if ($sv.ChangedRec -and $sv.RecId) {
            if ($ids -contains $sv.RecId) { [void](Set-DefaultDevice $sv.RecId 'default'); $msgs += 'recording restored' }
        }
        if ($sv.ChangedRecComm -and $sv.RecCommId) {
            if ($ids -contains $sv.RecCommId) { [void](Set-DefaultDevice $sv.RecCommId 'comm') }
        }
        $sv.Active = $false
        $sv.PlayId = ''; $sv.PlayCommId = ''; $sv.RecId = ''; $sv.RecCommId = ''
        $sv.ChangedComm = $false; $sv.ChangedRec = $false; $sv.ChangedRecComm = $false
        Save-Settings $set
        $script:Settings = $set
        $txt = if ($msgs.Count -gt 0) { $msgs -join '; ' } else { 'nothing needed restoring' }
        Log-Event "Restored default devices ($reason): $txt"
        return "Restored: $txt"
    } catch {
        Log-Event "Restore-Defaults error: $($_.Exception.Message)"
        return "Error: $($_.Exception.Message)"
    }
}

function Test-OutputPresent($name) {
    if (-not $name) { return $true }
    if (-not (Initialize-AudioModule)) { return $true }
    $list = Get-AudioList -Fresh
    return ($null -ne (Find-AudioDevice $list 'Playback' $name))
}

# ---------------------------------------------------------------- level meter (Windows Core Audio peak meter)
$MeterSource = @'
using System;
using System.Runtime.InteropServices;

[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
class AC3MMDeviceEnumeratorCom { }

[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAC3MMDeviceEnumerator
{
    int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
    int GetDefaultAudioEndpoint(int dataFlow, int role, out IAC3MMDevice device);
    int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IAC3MMDevice device);
    int RegisterEndpointNotificationCallback(IntPtr client);
    int UnregisterEndpointNotificationCallback(IntPtr client);
}

[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAC3MMDevice
{
    int Activate(ref Guid iid, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object iface);
    int OpenPropertyStore(int access, out IntPtr properties);
    int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
    int GetState(out int state);
}

[ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAC3AudioMeter
{
    int GetPeakValue(out float peak);
    int GetMeteringChannelCount(out int count);
    int GetChannelsPeakValues(int count, [MarshalAs(UnmanagedType.LPArray)] float[] peaks);
    int QueryHardwareSupport(out int mask);
}

public static class AC3Meter
{
    static string currentId = null;
    static IAC3AudioMeter meter = null;

    static void CloseMeter()
    {
        if (meter != null) { try { Marshal.ReleaseComObject(meter); } catch { } meter = null; }
        currentId = null;
    }

    public static float[] GetPeaks(string deviceId)
    {
        if (string.IsNullOrEmpty(deviceId)) { CloseMeter(); return null; }
        if (meter == null || currentId != deviceId)
        {
            CloseMeter();
            object enumObj = new AC3MMDeviceEnumeratorCom();
            IAC3MMDeviceEnumerator en = (IAC3MMDeviceEnumerator)enumObj;
            IAC3MMDevice dev;
            if (en.GetDevice(deviceId, out dev) != 0 || dev == null) { Marshal.ReleaseComObject(en); return null; }
            Guid iid = new Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064");
            object o;
            int hr = dev.Activate(ref iid, 23, IntPtr.Zero, out o);
            Marshal.ReleaseComObject(dev);
            Marshal.ReleaseComObject(en);
            if (hr != 0 || o == null) return null;
            meter = (IAC3AudioMeter)o;
            currentId = deviceId;
        }
        int n;
        if (meter.GetMeteringChannelCount(out n) != 0 || n <= 0) { CloseMeter(); return null; }
        float[] p = new float[n];
        if (meter.GetChannelsPeakValues(n, p) != 0) { CloseMeter(); return null; }
        return p;
    }

    public static void Release() { CloseMeter(); }
}
'@

function Initialize-Meter {
    if ($script:MeterReady) { return $true }
    try {
        if (-not ('AC3Meter' -as [type])) { Add-Type -TypeDefinition $MeterSource -Language CSharp -ErrorAction Stop }
        $script:MeterReady = $true
    } catch {
        $script:MeterErr = $_.Exception.Message
        Log-Event "Level meter helper could not be compiled: $($script:MeterErr)"
    }
    return $script:MeterReady
}

function Get-Peaks($deviceId) {
    if (-not (Initialize-Meter)) { return $null }
    try { return [AC3Meter]::GetPeaks($deviceId) } catch { return $null }
}

# ---------------------------------------------------------------- profiles
# ---------------------------------------------------------------- custom UI controls (EQ sliders, meters, status pill)
$UiSource = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

// Shared drawing helpers
public static class AC3Draw
{
    public static GraphicsPath Round(RectangleF r, float radius)
    {
        GraphicsPath p = new GraphicsPath();
        float d = Math.Min(radius * 2f, Math.Min(r.Width, r.Height));
        if (d <= 0f) { p.AddRectangle(r); return p; }
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }
}

// Vertical slider used by the equalizer (value in dB, mouse / wheel / keyboard).
public class AC3Slider : Control
{
    public event EventHandler ValueChanged;
    public Color TrackColor = Color.FromArgb(58, 62, 72);
    public Color FillColor = Color.FromArgb(76, 141, 255);
    public Color ThumbColor = Color.FromArgb(236, 238, 242);
    public Color DisabledColor = Color.FromArgb(88, 92, 102);

    double _min = -12.0, _max = 12.0, _step = 0.5, _val = 0.0;
    bool _drag;

    public AC3Slider()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw |
                 ControlStyles.Selectable, true);
        TabStop = true;
        Size = new Size(36, 190);
    }

    public double Minimum { get { return _min; } set { _min = value; Invalidate(); } }
    public double Maximum { get { return _max; } set { _max = value; Invalidate(); } }
    public double Step { get { return _step; } set { _step = value > 0 ? value : 0.5; } }

    public double Value
    {
        get { return _val; }
        set { SetValue(value, true); }
    }

    public void SetValueSilently(double v) { SetValue(v, false); }

    void SetValue(double v, bool raise)
    {
        if (double.IsNaN(v) || double.IsInfinity(v)) v = 0.0;
        v = Math.Round(v / _step) * _step;
        v = Math.Max(_min, Math.Min(_max, v));
        if (v == _val) return;
        _val = v;
        Invalidate();
        if (raise && ValueChanged != null) ValueChanged(this, EventArgs.Empty);
    }

    float Pad { get { return 12f; } }
    float YFor(double v)
    {
        float top = Pad, bot = Height - Pad;
        return (float)(bot - (v - _min) / (_max - _min) * (bot - top));
    }
    double ValueAt(int y)
    {
        double top = Pad, bot = Height - Pad;
        double t = (bot - y) / (bot - top);
        return _min + t * (_max - _min);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(BackColor);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        bool en = Enabled;
        float cx = Width / 2f, top = Pad, bot = Height - Pad;
        float y0 = YFor(0.0), yv = YFor(_val);

        using (Pen p = new Pen(en ? TrackColor : Color.FromArgb(44, 47, 55), 4f))
        {
            p.StartCap = LineCap.Round; p.EndCap = LineCap.Round;
            g.DrawLine(p, cx, top, cx, bot);
        }
        using (Pen p = new Pen(Color.FromArgb(120, 128, 142), 1f))
        {
            g.DrawLine(p, cx - 10f, y0, cx + 10f, y0);
        }
        using (Pen p = new Pen(en ? FillColor : DisabledColor, 4f))
        {
            p.StartCap = LineCap.Round; p.EndCap = LineCap.Round;
            g.DrawLine(p, cx, y0, cx, yv);
        }
        const float r = 8f;
        using (SolidBrush b = new SolidBrush(en ? ThumbColor : DisabledColor))
        {
            g.FillEllipse(b, cx - r, yv - r, 2f * r, 2f * r);
        }
        if (Focused && en)
        {
            using (Pen p = new Pen(FillColor, 2f))
            {
                g.DrawEllipse(p, cx - r - 2f, yv - r - 2f, 2f * r + 4f, 2f * r + 4f);
            }
        }
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        if (e.Button == MouseButtons.Left && Enabled)
        {
            Focus();
            _drag = true;
            Value = ValueAt(e.Y);
        }
        base.OnMouseDown(e);
    }
    protected override void OnMouseMove(MouseEventArgs e)
    {
        if (_drag) Value = ValueAt(e.Y);
        base.OnMouseMove(e);
    }
    protected override void OnMouseUp(MouseEventArgs e)
    {
        _drag = false;
        base.OnMouseUp(e);
    }
    protected override void OnMouseDoubleClick(MouseEventArgs e)
    {
        if (Enabled) Value = 0.0;
        base.OnMouseDoubleClick(e);
    }
    protected override void OnMouseWheel(MouseEventArgs e)
    {
        if (Enabled) Value = _val + (e.Delta > 0 ? _step : -_step);
        base.OnMouseWheel(e);
    }
    protected override bool IsInputKey(Keys keyData)
    {
        switch (keyData & Keys.KeyCode)
        {
            case Keys.Up: case Keys.Down: case Keys.Left: case Keys.Right:
            case Keys.PageUp: case Keys.PageDown: case Keys.Home: case Keys.End:
                return true;
        }
        return base.IsInputKey(keyData);
    }
    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (Enabled)
        {
            switch (e.KeyCode)
            {
                case Keys.Up: case Keys.Right: Value = _val + _step; e.Handled = true; break;
                case Keys.Down: case Keys.Left: Value = _val - _step; e.Handled = true; break;
                case Keys.PageUp: Value = _val + 3.0; e.Handled = true; break;
                case Keys.PageDown: Value = _val - 3.0; e.Handled = true; break;
                case Keys.Home: Value = _max; e.Handled = true; break;
                case Keys.End: Value = _min; e.Handled = true; break;
                case Keys.Delete: Value = 0.0; e.Handled = true; break;
            }
        }
        base.OnKeyDown(e);
    }
    protected override void OnGotFocus(EventArgs e) { Invalidate(); base.OnGotFocus(e); }
    protected override void OnLostFocus(EventArgs e) { Invalidate(); base.OnLostFocus(e); }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }
}

// Horizontal level bar with a green / amber / red gradient.
public class AC3Bar : Control
{
    public Color TrackColor = Color.FromArgb(40, 43, 51);
    public Color LowColor = Color.FromArgb(52, 199, 120);
    public Color MidColor = Color.FromArgb(240, 196, 60);
    public Color HighColor = Color.FromArgb(235, 87, 87);
    int _min = 0, _max = 100, _val = 0;

    public AC3Bar()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        Size = new Size(360, 16);
    }

    public int Minimum { get { return _min; } set { _min = value; Invalidate(); } }
    public int Maximum { get { return _max; } set { _max = value; Invalidate(); } }
    public int Value
    {
        get { return _val; }
        set
        {
            int v = Math.Max(_min, Math.Min(_max, value));
            if (v == _val) return;
            _val = v;
            Invalidate();
        }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(BackColor);
        if (Width < 4 || Height < 4) return;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        RectangleF full = new RectangleF(0.5f, 0.5f, Width - 1f, Height - 1f);
        float rad = full.Height / 2f;
        using (GraphicsPath track = AC3Draw.Round(full, rad))
        using (SolidBrush tb = new SolidBrush(Enabled ? TrackColor : Color.FromArgb(34, 36, 43)))
        {
            g.FillPath(tb, track);
        }
        if (!Enabled || _max <= _min || _val <= _min) return;
        float w = (float)(_val - _min) / (float)(_max - _min) * full.Width;
        if (w < full.Height) w = full.Height;
        RectangleF fill = new RectangleF(full.X, full.Y, w, full.Height);
        using (GraphicsPath fp = AC3Draw.Round(fill, rad))
        using (LinearGradientBrush lb = new LinearGradientBrush(
                   new RectangleF(0f, 0f, Math.Max(2f, full.Width), full.Height),
                   LowColor, HighColor, LinearGradientMode.Horizontal))
        {
            ColorBlend cb = new ColorBlend(4);
            cb.Colors = new Color[] { LowColor, LowColor, MidColor, HighColor };
            cb.Positions = new float[] { 0f, 0.72f, 0.9f, 1f };
            lb.InterpolationColors = cb;
            g.FillPath(lb, fp);
        }
    }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }
}

// Rounded status pill: coloured dot + text.
public class AC3Pill : Control
{
    Color _dot = Color.FromArgb(130, 136, 148);
    string _label = "";
    public Color Fill = Color.FromArgb(38, 42, 52);

    public AC3Pill()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        Size = new Size(140, 28);
    }
    public Color Dot { get { return _dot; } set { _dot = value; Invalidate(); } }
    public string Label { get { return _label; } set { _label = value ?? ""; Invalidate(); } }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(BackColor);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1f, Height - 1f);
        using (GraphicsPath p = AC3Draw.Round(r, r.Height / 2f))
        using (SolidBrush b = new SolidBrush(Fill))
        {
            g.FillPath(b, p);
        }
        float d = 10f, cy = Height / 2f;
        using (SolidBrush b = new SolidBrush(_dot))
        {
            g.FillEllipse(b, 12f, cy - d / 2f, d, d);
        }
        Rectangle tr = new Rectangle(28, 0, Math.Max(1, Width - 34), Height);
        TextRenderer.DrawText(g, _label, Font, tr, ForeColor,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }
}

// Frequency-response curve of the equalizer (same filter maths as the engine).
public class AC3Curve : Control
{
    public Color Accent = Color.FromArgb(76, 141, 255);
    public Color Grid = Color.FromArgb(48, 52, 62);
    public Color PlotColor = Color.FromArgb(27, 29, 35);
    public Color TextColor = Color.FromArgb(138, 145, 158);

    static readonly double[] F = new double[] { 31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000 };
    static readonly string[] L = new string[] { "31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k" };
    double[] _gains = new double[10];
    double _pre = 0.0;
    bool _auto = true, _on = true;
    public double SampleRate = 48000.0;

    public AC3Curve()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        Size = new Size(560, 130);
        Font = new Font("Segoe UI", 7.5f);
    }

    public void SetState(double[] gains, double preampDb, bool autoPreamp, bool active)
    {
        for (int i = 0; i < 10; i++) _gains[i] = (gains != null && i < gains.Length) ? gains[i] : 0.0;
        _pre = preampDb; _auto = autoPreamp; _on = active;
        Invalidate();
    }

    // RBJ cookbook coefficients, identical to engine/src/Equalizer.h
    static double[] Coef(int band, double gdb, double fs)
    {
        double A = Math.Pow(10.0, gdb / 40.0);
        double w0 = 2.0 * Math.PI * F[band] / fs;
        double cw = Math.Cos(w0), sw = Math.Sin(w0);
        double b0, b1, b2, a0, a1, a2;
        if (band == 0 || band == 9)
        {
            double alpha = sw / 2.0 * Math.Sqrt(2.0);
            double tsa = 2.0 * Math.Sqrt(A) * alpha;
            if (band == 0)
            {
                b0 = A * ((A + 1) - (A - 1) * cw + tsa);
                b1 = 2 * A * ((A - 1) - (A + 1) * cw);
                b2 = A * ((A + 1) - (A - 1) * cw - tsa);
                a0 = (A + 1) + (A - 1) * cw + tsa;
                a1 = -2 * ((A - 1) + (A + 1) * cw);
                a2 = (A + 1) + (A - 1) * cw - tsa;
            }
            else
            {
                b0 = A * ((A + 1) + (A - 1) * cw + tsa);
                b1 = -2 * A * ((A - 1) + (A + 1) * cw);
                b2 = A * ((A + 1) + (A - 1) * cw - tsa);
                a0 = (A + 1) - (A - 1) * cw + tsa;
                a1 = 2 * ((A - 1) - (A + 1) * cw);
                a2 = (A + 1) - (A - 1) * cw - tsa;
            }
        }
        else
        {
            double alpha = sw / (2.0 * 1.41);
            b0 = 1 + alpha * A; b1 = -2 * cw; b2 = 1 - alpha * A;
            a0 = 1 + alpha / A; a1 = -2 * cw; a2 = 1 - alpha / A;
        }
        return new double[] { b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0 };
    }

    static double MagDb(double[] c, double w)
    {
        double cw = Math.Cos(w), sw = Math.Sin(w), c2 = Math.Cos(2 * w), s2 = Math.Sin(2 * w);
        double nr = c[0] + c[1] * cw + c[2] * c2, ni = -(c[1] * sw + c[2] * s2);
        double dr = 1.0 + c[3] * cw + c[4] * c2, di = -(c[3] * sw + c[4] * s2);
        return 10.0 * Math.Log10((nr * nr + ni * ni) / (dr * dr + di * di));
    }

    public double ResponseDb(double hz)
    {
        double total = _pre, maxBoost = 0.0;
        for (int b = 0; b < 10; b++)
        {
            double g = _gains[b];
            if (Math.Abs(g) < 0.05 || F[b] >= 0.45 * SampleRate) continue;
            if (g > maxBoost) maxBoost = g;
            total += MagDb(Coef(b, g, SampleRate), 2.0 * Math.PI * hz / SampleRate);
        }
        if (_auto) total -= maxBoost;
        return total;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(BackColor);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        if (Width < 80 || Height < 60) return;
        RectangleF plot = new RectangleF(34f, 8f, Width - 34f - 10f, Height - 8f - 18f);
        using (GraphicsPath pp = AC3Draw.Round(plot, 6f))
        using (SolidBrush pb = new SolidBrush(PlotColor))
        {
            g.FillPath(pb, pp);
        }
        const double dbMin = -18.0, dbMax = 18.0;
        Func<double, float> yOf = delegate(double db)
        {
            double t = (db - dbMin) / (dbMax - dbMin);
            return (float)(plot.Bottom - t * plot.Height);
        };
        Func<double, float> xOf = delegate(double hz)
        {
            double t = Math.Log10(hz / 20.0) / 3.0; // 20 Hz .. 20 kHz
            return (float)(plot.Left + t * plot.Width);
        };

        using (Pen gp = new Pen(Grid, 1f))
        using (SolidBrush tb = new SolidBrush(TextColor))
        {
            double[] marks = new double[] { -12, -6, 0, 6, 12 };
            for (int i = 0; i < marks.Length; i++)
            {
                float y = yOf(marks[i]);
                g.DrawLine(gp, plot.Left, y, plot.Right, y);
                string s = (marks[i] > 0 ? "+" : "") + marks[i].ToString("0");
                g.DrawString(s, Font, tb, 4f, y - 7f);
            }
            for (int i = 0; i < 10; i++)
            {
                float x = xOf(F[i]);
                g.DrawLine(gp, x, plot.Top, x, plot.Bottom);
                SizeF sz = g.MeasureString(L[i], Font);
                g.DrawString(L[i], Font, tb, x - sz.Width / 2f, plot.Bottom + 2f);
            }
        }

        List<PointF> pts = new List<PointF>();
        int n = (int)plot.Width;
        for (int i = 0; i <= n; i += 2)
        {
            double hz = 20.0 * Math.Pow(10.0, 3.0 * i / plot.Width);
            double db = Math.Max(dbMin, Math.Min(dbMax, ResponseDb(hz)));
            pts.Add(new PointF(plot.Left + i, yOf(db)));
        }
        if (pts.Count < 2) return;
        Color line = _on ? Accent : Color.FromArgb(110, 116, 128);
        float zeroY = yOf(0.0);
        List<PointF> poly = new List<PointF>(pts);
        poly.Add(new PointF(pts[pts.Count - 1].X, zeroY));
        poly.Add(new PointF(pts[0].X, zeroY));
        GraphicsState st = g.Save();
        using (GraphicsPath clip = AC3Draw.Round(plot, 6f))
        {
            g.SetClip(clip);
            using (SolidBrush fb = new SolidBrush(Color.FromArgb(_on ? 48 : 26, line)))
            {
                g.FillPolygon(fb, poly.ToArray());
            }
            using (Pen lp = new Pen(line, 2f))
            {
                lp.LineJoin = LineJoin.Round;
                g.DrawLines(lp, pts.ToArray());
            }
        }
        g.Restore(st);
    }
}
'@

function Initialize-UiControls {
    if ($null -ne $script:UiReady) { return $script:UiReady }
    try {
        if (-not ('AC3Slider' -as [type])) {
            Add-Type -TypeDefinition $UiSource -Language CSharp -ReferencedAssemblies 'System.Windows.Forms', 'System.Drawing' -ErrorAction Stop
        }
        $script:UiReady = $true
    } catch {
        $script:UiReady = $false
        Log-Event "Custom UI controls could not be compiled (using plain controls): $($_.Exception.Message)"
    }
    return $script:UiReady
}

$script:Theme = @{
    Bg     = [System.Drawing.Color]::FromArgb(23, 24, 28)
    Side   = [System.Drawing.Color]::FromArgb(18, 19, 23)
    Card   = [System.Drawing.Color]::FromArgb(30, 32, 38)
    Field  = [System.Drawing.Color]::FromArgb(37, 40, 48)
    Hover  = [System.Drawing.Color]::FromArgb(48, 52, 62)
    Border = [System.Drawing.Color]::FromArgb(56, 60, 71)
    Text   = [System.Drawing.Color]::FromArgb(232, 234, 238)
    Muted  = [System.Drawing.Color]::FromArgb(146, 152, 164)
    Accent = [System.Drawing.Color]::FromArgb(76, 141, 255)
    AccentDark = [System.Drawing.Color]::FromArgb(54, 112, 222)
    NavOn  = [System.Drawing.Color]::FromArgb(36, 48, 74)
    Good   = [System.Drawing.Color]::FromArgb(52, 199, 120)
    Bad    = [System.Drawing.Color]::FromArgb(235, 87, 87)
    Warn   = [System.Drawing.Color]::FromArgb(240, 196, 60)
}

function Prompt-Text($title, $prompt, $default) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $title
    $f.Size = New-Object System.Drawing.Size(400, 160)
    $f.StartPosition = 'CenterScreen'
    $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false
    $f.MinimizeBox = $false
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $prompt
    $l.Location = New-Object System.Drawing.Point(12, 12)
    $l.Size = New-Object System.Drawing.Size(360, 20)
    $f.Controls.Add($l)
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Text = $default
    $tb.Location = New-Object System.Drawing.Point(12, 38)
    $tb.Size = New-Object System.Drawing.Size(360, 22)
    $f.Controls.Add($tb)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'OK'
    $ok.Location = New-Object System.Drawing.Point(206, 75)
    $ok.DialogResult = 'OK'
    $f.Controls.Add($ok)
    $cn = New-Object System.Windows.Forms.Button
    $cn.Text = 'Cancel'
    $cn.Location = New-Object System.Drawing.Point(292, 75)
    $cn.DialogResult = 'Cancel'
    $f.Controls.Add($cn)
    $f.AcceptButton = $ok
    $f.CancelButton = $cn
    $res = ''
    if ($f.ShowDialog() -eq 'OK') { $res = $tb.Text.Trim() }
    $f.Dispose()
    return $res
}

# ---------------------------------------------------------------- equalizer (live)
function Write-EqControl($c) {
    # The engine polls ac3-control.ini (next to engine.exe) every 50 ms and applies the eq_* keys live.
    # Other keys in that file (Control Center trims, reload, stop) are preserved.
    try {
        $path = Join-Path $AppDir 'ac3-control.ini'
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $keep = New-Object System.Collections.ArrayList
        if (Test-Path -LiteralPath $path) {
            foreach ($l in @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue)) {
                if ($l -match '^\s*(eq|eq_bands|eq_preamp|eq_auto_preamp)\s*=') { continue }
                [void]$keep.Add([string]$l)
            }
        }
        [void]$keep.Add("eq=$(if ($c.Eq) { 1 } else { 0 })")
        [void]$keep.Add("eq_bands=$(ConvertTo-EqBandText $c.EqBands)")
        [void]$keep.Add("eq_preamp=$(([double]$c.EqPreamp).ToString('0.##', $inv))")
        [void]$keep.Add("eq_auto_preamp=$(if ($c.EqAuto) { 1 } else { 0 })")
        $enc = New-Object System.Text.UTF8Encoding($false)
        $tmp = "$path.tmp"
        [System.IO.File]::WriteAllLines($tmp, [string[]]$keep.ToArray(), $enc)
        $moved = $false
        for ($i = 0; $i -lt 6 -and -not $moved; $i++) {
            try { Move-Item -LiteralPath $tmp -Destination $path -Force -ErrorAction Stop; $moved = $true }
            catch { Start-Sleep -Milliseconds 40 }      # engine has the file open for a moment
        }
        if (-not $moved) {
            [System.IO.File]::WriteAllLines($path, [string[]]$keep.ToArray(), $enc)
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
        return $true
    } catch {
        Log-Event "Could not write the equalizer control file: $($_.Exception.Message)"
        return $false
    }
}

function Test-EngineEqSupport {
    # engine.exe builds that contain the equalizer carry the config key name 'eq_bands'
    try {
        if (-not (Test-Path -LiteralPath $Engine)) { return $false }
        $bytes = [System.IO.File]::ReadAllBytes($Engine)
        return [System.Text.Encoding]::GetEncoding(28591).GetString($bytes).Contains('eq_bands')
    } catch { return $false }
}

function Save-Profile($name) {
    $cfg = Get-Config
    $set = Get-Settings
    $pair = ''
    if ((-not $cfg.Loopback) -and $set.PairMap.ContainsKey($cfg.In)) { $pair = [string]$set.PairMap[$cfg.In] }
    $p = @{
        Name = $name; In = $cfg.In; Out = $cfg.Out; Loopback = [bool]$cfg.Loopback; Mode = $cfg.Mode
        Bitrate = $cfg.Bitrate; DtsRate = $cfg.DtsRate; Upmix = $cfg.Upmix; Latency = $cfg.Latency; Safe = $cfg.Safe; Pair = $pair
        Eq = [bool]$cfg.Eq; EqBands = (ConvertTo-EqBandText $cfg.EqBands); EqPreamp = [double]$cfg.EqPreamp; EqAuto = [bool]$cfg.EqAuto
    }
    $others = @($set.Profiles | Where-Object { $_.Name -ne $name })
    $set.Profiles = @($others) + @($p)
    Save-Settings $set
    $script:Settings = $set
    Log-Event "Profile saved: $name"
}

function Remove-Profile($name) {
    $set = Get-Settings
    $set.Profiles = @($set.Profiles | Where-Object { $_.Name -ne $name })
    Save-Settings $set
    $script:Settings = $set
    Log-Event "Profile deleted: $name"
}

function Apply-Profile($name) {
    $set = Get-Settings
    $p = @($set.Profiles | Where-Object { $_.Name -eq $name }) | Select-Object -First 1
    if (-not $p) { return 'Profile not found.' }
    $c = Get-Config
    $c.In = [string]$p.In
    $c.Out = [string]$p.Out
    $c.Loopback = [bool]$p.Loopback
    $c.Mode = [string]$p.Mode
    $c.Bitrate = [int]$p.Bitrate
    $c.DtsRate = [string]$p.DtsRate
    $c.Upmix = [string]$p.Upmix
    $c.Latency = [string]$p.Latency
    $c.Safe = $(if ($p.Safe) { [int]$p.Safe } else { $null })
    if ($null -ne $p.EqBands) {
        $c.Eq = [bool]$p.Eq
        $c.EqBands = ConvertFrom-EqBands ([string]$p.EqBands)
        $c.EqPreamp = [double]$p.EqPreamp
        $c.EqAuto = [bool]$p.EqAuto
    }
    Write-Config $c
    [void](Write-EqControl $c)
    if ($p.Pair) {
        $pin = [string]$p.In; $ppair = [string]$p.Pair
        [void](Update-Settings { param($s) $s.PairMap[$pin] = $ppair })
    }
    Log-Event "Profile applied: $name"
    $r = Restart-Engine
    [void](Switch-ToCable "profile $name")
    return $r
}

# ---------------------------------------------------------------- stop engine / cached device list
$script:DevCache = @{ Dev = $null; Time = [datetime]::MinValue }
$script:ExitRequested = $false

function Get-CachedDevices([switch]$Refresh) {
    $c = $script:DevCache
    if ($Refresh -or (-not $c.Dev) -or (((Get-Date) - $c.Time).TotalSeconds -gt 180)) {
        $c.Dev = Get-Devices
        $c.Time = Get-Date
    }
    return $c.Dev
}

function Stop-EngineNow {
    # force-stops supervisor + engine and keeps them stopped until the user starts/restarts
    $script:Mon.Suppress = (Get-Date).AddSeconds(30)
    [void](Update-Settings { param($s) $s.UserStopped = $true })
    Stop-Supervisors
    Start-Sleep -Milliseconds 300
    for ($i = 0; $i -lt 4; $i++) {
        Get-EngineProcs | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 400
        if ((Get-EngineProcs).Count -eq 0) { break }
    }
    $left = (Get-EngineProcs).Count
    $script:Mon.Switched = $false
    $msg = $(if ($left -eq 0) { 'Engine stopped.' } else { "Could not stop $left engine process(es)." })
    $set = Get-Settings
    if ($set.RestoreOnStop -and $set.Saved.Active) { $msg += ' ' + (Restore-Defaults 'engine stopped by user') }
    Log-Event "Stop engine (user): $msg"
    return $msg
}

# ---------------------------------------------------------------- restart
function Get-EngineProcs {
    @(Get-Process -Name engine -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -eq $Engine } catch { $true }
    })
}

function Restart-Engine {
    $script:Mon.Suppress = (Get-Date).AddSeconds(25)
    if ($script:Settings.UserStopped) { [void](Update-Settings { param($s) $s.UserStopped = $false }) }
    Get-EngineProcs | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 800

    if ($script:Settings.Supervise -and (Find-Supervisor) -and ((Get-SupervisorProcs).Count -eq 0)) {
        [void](Start-Supervisor)
    }
    $sup = Get-SupervisorProcs

    if ($sup.Count -gt 0) {
        $deadline = (Get-Date).AddSeconds(8)
        while ((Get-Date) -lt $deadline) {
            if ((Get-EngineProcs).Count -gt 0) { return 'Engine restarted (by supervisor).' }
            Start-Sleep -Milliseconds 500
        }
    }
    if ((Get-EngineProcs).Count -eq 0) {
        Start-EngineDirect
        Start-Sleep -Milliseconds 800
        return 'Engine started.'
    }
    return 'Engine restarted.'
}

# ---------------------------------------------------------------- guide text
function Get-GuideText {
@'
WHAT THE SETTINGS MEAN  (Virtual AC3 Encoder Switcher v2)
=========================================================

HOW THE PIECES FIT
  Your apps -> VB-CABLE or VAC (the virtual cable's PLAYBACK end)
            -> engine listens to it (loopback) or to the cable's RECORDING end
            -> encodes to Dolby Digital 5.1 / DTS 5.1 / or passes stereo PCM
            -> sends it to the Output device (your TV over HDMI, or optical).

--- AUDIO TAB ---

LOOPBACK
  ON  : Input must be a PLAYBACK device (e.g. "CABLE Input", "Line 1").
        The engine records what Windows plays into it.
  OFF : Input must be a RECORDING device (e.g. "CABLE Output", "Line 1").
  Both work. Keep the checkbox and the Input choice consistent - the Input
  list switches when you tick/untick it.

OUTPUT DEVICE
  The TV's HDMI audio entry or an optical (S/PDIF) output.
  "Auto" picks the first optical output.

OUTPUT MODE
  Dolby Digital 5.1 (ac3) : works on almost every TV/receiver.
  DTS 5.1 (dts)           : the TV/receiver must accept DTS - many LG TVs do
                            not. If silent, go back to AC3.
  PCM stereo 2.0 (pcm)    : plain 2-channel PCM, no surround.

AC3 BITRATE   640 kbps = best; 448 kbps = lighter / more compatible.
DTS RATE      full = 1536 kbps; half = 768 kbps (try if full gives dropouts).

STEREO -> 5.1 UPMIX
  Only affects plain STEREO sources. A real 5.1 source is NOT touched.
  Sources with more than 5.1 channels (e.g. 7.1) are folded down to 5.1.
  A real 5.1 source is never reduced to stereo.
  For true 5.1: set the cable to 5.1 in Windows (Sound > Configure) and play
  5.1 content in a player that outputs 5.1 (VLC, MPC-HC, Kodi, games).

LATENCY PRESET
  extreme ~3 ms DTS / ~5 ms AC3   fast ~5 / ~10   balanced ~10 / ~16
  safe ~16 / ~21                  relaxed ~32 ms
  Lower = less delay, more risk of crackles. Games: fast. Films: balanced.
  The engine has no fixed "delay in ms" setting; fix lip-sync in the video
  player (audio offset) or the receiver/TV (lip-sync / audio delay).

--- DEVICES TAB ---

SWITCHING WINDOWS' DEFAULT DEVICES
  When the engine starts, the app remembers your current default playback
  (and optionally recording) device, then makes the cable the default so all
  apps feed the encoder. When the engine stops (or you exit with "Yes"), your
  previous devices are put back. The remembered devices are saved on disk, so
  a crash or reboot can still restore them. The cable itself is never saved
  as "previous".
  Loopback ON : the Input device is the playback device that becomes default.
  Loopback OFF: the engine listens to a RECORDING device, so Windows needs
                the matching PLAYBACK end of the same cable as default. The
                app guesses the pair from the names (CABLE Output <-> CABLE
                Input; VAC "Line 1" <-> "Line 1") and lets you override it.
  Needs the AudioDeviceCmdlets module (DLL next to the program, or installed).

DEFAULT COMMUNICATIONS DEVICE
  Windows has two playback defaults: "Default" and "Default Communications"
  (used by Teams, Discord, etc.). Ticking this moves both to the cable.

SWITCH THE DEFAULT RECORDING DEVICE (optional, OFF)
  The engine opens its input by NAME, so Windows' default recording device
  does not need to change. If you turn this on, every app that uses the
  default microphone (Discord, Zoom, OBS...) records the cable instead of
  your real microphone while the engine runs. Leave it off.

AUTO-RECOVER (engine running but no sound)
  - Restarts the engine when the output device comes back (TV switched back
    on, HDMI re-plugged) and after the PC wakes from sleep. HDMI/TV
    re-negotiation and sleep are common reasons a running engine goes silent.
  - Experimental: restarts if audio is playing into the cable but the engine
    uses no CPU for ~20 s (looks frozen). May rarely restart needlessly.
  - Every restart is written to the switcher log (Tools > View switcher log),
    so you can see what triggered it.

--- LEVELS TAB ---
  Live peak meters per channel of what your apps send into the cable (read
  from Windows). Real 5.1 content lights several rows; stereo lights only
  Front L/R. It does not show the engine's internal channels after upmixing.

--- PROFILES TAB ---
  Save the current engine settings under a name (one per TV). Apply them
  from this tab or the tray menu: the engine restarts and the audio devices
  are switched.

--- STARTUP TAB ---
  Run at startup : the tray icon starts at logon, starts the engine, and
                   takes over from the engine's own auto-start entries.
  Supervisor     : supervisor.vbs watches the engine and restarts it if it
                   stops or crashes. Unticked = no automatic restart.

THE PROJECT'S OWN DRIVER (not included here, you do not need it)
  Needs Secure Boot OFF and Windows test-signing mode. VB-CABLE/VAC do the
  same job and are signed - skip the driver.

CHANNEL TRIMS (Control Center)
  The Control Center can change per-speaker levels (front, center, LFE,
  surround) inside the engine while it runs. This app cannot: the way the
  Control Center talks to the engine is not documented. Use the Control
  Center for that, or ask the engine author for a config key.

EQUALIZER
  10-band graphic equalizer (31 Hz - 16 kHz, +/-12 dB) built into the engine, applied
  to all channels just before the AC3 / DTS encode. Sliders on the Equalizer page act
  live while audio plays. 'Auto pre-amp' lowers the level by the largest boost so a boost
  can never clip. Needs the updated engine.exe (the page tells you if yours has no EQ).

PROBLEM DETECTION
  The tray icon turns RED with a "!" and shows a notification only when the engine
  was running and then stops or reports an error. A stopped engine, or one you stopped
  yourself, is never reported. Click the notification for causes and fixes.
  Example: 0x88890008 = the chosen output refuses Dolby Digital/DTS (e.g. you
  picked "Speakers" instead of HDMI).

TV / ARC NOTE
  TV speakers play a stereo mix. For real 5.1 the TV must pass the stream
  to a receiver/soundbar (ARC/eARC), or the PC must feed a receiver.
'@
}

# ---------------------------------------------------------------- settings window
function Set-ButtonStyle($b, [bool]$primary) {
    $t = $script:Theme
    $b.FlatStyle = 'Flat'
    $b.UseVisualStyleBackColor = $false
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    if ($primary) {
        $b.BackColor = $t.Accent
        $b.ForeColor = [System.Drawing.Color]::White
        $b.FlatAppearance.BorderSize = 0
        $b.FlatAppearance.MouseOverBackColor = $t.AccentDark
        $b.FlatAppearance.MouseDownBackColor = $t.AccentDark
    } else {
        $b.BackColor = $t.Field
        $b.ForeColor = $t.Text
        $b.FlatAppearance.BorderSize = 1
        $b.FlatAppearance.BorderColor = $t.Border
        $b.FlatAppearance.MouseOverBackColor = $t.Hover
        $b.FlatAppearance.MouseDownBackColor = $t.Border
    }
}

function New-LevelBar {
    if (Initialize-UiControls) { return (New-Object AC3Bar) }
    return (New-Object System.Windows.Forms.ProgressBar)
}

function Set-Pill($pill, $text, $color) {
    if ($pill -is [System.Windows.Forms.Label]) { $pill.Text = [string]$text; $pill.ForeColor = $color }
    else { $pill.Label = [string]$text; $pill.Dot = $color }
}

function Show-Settings {
    $state = @{ Dev = (Get-Devices); StartScanned = $false; MeterDev = $null; LastN = -1; Loading = $false
                EqLoading = $false; EqDirty = $false
                Smooth = @(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0) }
    $script:Settings = Get-Settings
    $uiOk = Initialize-UiControls
    $th = $script:Theme
    $eqSupported = Test-EngineEqSupport

    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'AC3 Encoder Switcher - Settings'
    $f.ClientSize = New-Object System.Drawing.Size(800, 604)
    $f.StartPosition = 'CenterScreen'
    $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false
    $f.MinimizeBox = $false
    $f.TopMost = $false
    $f.BackColor = $th.Bg
    $f.ForeColor = $th.Text
    $f.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    $tip = New-Object System.Windows.Forms.ToolTip
    $tip.AutoPopDelay = 12000

    # ---- sidebar: title, engine status pill, page navigation
    $side = New-Object System.Windows.Forms.Panel
    $side.Location = New-Object System.Drawing.Point(0, 0)
    $side.Size = New-Object System.Drawing.Size(180, 604)
    $side.BackColor = $th.Side
    $f.Controls.Add($side)

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text = 'AC3 Encoder'
    $lblTitle.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 14)
    $lblTitle.ForeColor = $th.Text
    $lblTitle.AutoSize = $true
    $lblTitle.Location = New-Object System.Drawing.Point(16, 16)
    $side.Controls.Add($lblTitle)
    $lblSub = New-Object System.Windows.Forms.Label
    $lblSub.Text = 'Switcher & settings'
    $lblSub.ForeColor = $th.Muted
    $lblSub.AutoSize = $true
    $lblSub.Location = New-Object System.Drawing.Point(18, 46)
    $side.Controls.Add($lblSub)

    if ($uiOk) {
        $pill = New-Object AC3Pill
        $pill.Size = New-Object System.Drawing.Size(148, 28)
        $pill.Fill = $th.Card
    } else {
        $pill = New-Object System.Windows.Forms.Label
        $pill.AutoSize = $false
        $pill.Size = New-Object System.Drawing.Size(148, 28)
        $pill.TextAlign = 'MiddleLeft'
    }
    $pill.Location = New-Object System.Drawing.Point(16, 76)
    $pill.BackColor = $th.Side
    $pill.ForeColor = $th.Text
    $side.Controls.Add($pill)

    $pageNames = @('Audio', 'Equalizer', 'Devices', 'Levels', 'Profiles', 'Startup', 'Tools')
    $pages = @()
    $navBtns = @()
    for ($pi = 0; $pi -lt $pageNames.Count; $pi++) {
        $pg = New-Object System.Windows.Forms.Panel
        $pg.Location = New-Object System.Drawing.Point(196, 16)
        $pg.Size = New-Object System.Drawing.Size(588, 480)
        $pg.BackColor = $th.Bg
        $pg.Visible = $false
        $f.Controls.Add($pg)
        $pages += $pg

        $nb = New-Object System.Windows.Forms.Button
        $nb.Text = '   ' + $pageNames[$pi]
        $nb.Tag = $pi
        $nb.Location = New-Object System.Drawing.Point(8, (126 + $pi * 42))
        $nb.Size = New-Object System.Drawing.Size(164, 38)
        $nb.FlatStyle = 'Flat'
        $nb.UseVisualStyleBackColor = $false
        $nb.FlatAppearance.BorderSize = 0
        $nb.FlatAppearance.MouseOverBackColor = $th.Card
        $nb.FlatAppearance.MouseDownBackColor = $th.NavOn
        $nb.BackColor = $th.Side
        $nb.ForeColor = $th.Text
        $nb.TextAlign = 'MiddleLeft'
        $nb.Font = New-Object System.Drawing.Font('Segoe UI', 10)
        $nb.Cursor = [System.Windows.Forms.Cursors]::Hand
        $side.Controls.Add($nb)
        $navBtns += $nb
    }
    $tabAudio = $pages[0]; $tabEq = $pages[1]; $tabDev = $pages[2]; $tabLevels = $pages[3]
    $tabProf = $pages[4]; $tabStart = $pages[5]; $tabTools = $pages[6]

    $parent = $tabAudio

    function Add-Label($text, $x, $y) {
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $text
        $l.Location = New-Object System.Drawing.Point($x, $y)
        $l.AutoSize = $true
        $l.ForeColor = $th.Text
        $parent.Controls.Add($l)
        return $l
    }
    function Add-Note($text, $x, $y, $w, $h) {
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $text
        $l.Location = New-Object System.Drawing.Point($x, $y)
        $l.Size = New-Object System.Drawing.Size($w, $h)
        $l.ForeColor = $th.Muted
        $parent.Controls.Add($l)
        return $l
    }
    function Add-Combo($x, $y, $w) {
        $c = New-Object System.Windows.Forms.ComboBox
        $c.DropDownStyle = 'DropDownList'
        $c.FlatStyle = 'Flat'
        $c.BackColor = $th.Field
        $c.ForeColor = $th.Text
        $c.Location = New-Object System.Drawing.Point($x, $y)
        $c.Size = New-Object System.Drawing.Size($w, 24)
        $parent.Controls.Add($c)
        return $c
    }
    function Add-Button($text, $x, $y, $w, [switch]$Primary) {
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $text
        $b.Location = New-Object System.Drawing.Point($x, $y)
        $b.Size = New-Object System.Drawing.Size($w, 32)
        Set-ButtonStyle $b ([bool]$Primary)
        $parent.Controls.Add($b)
        return $b
    }
    function Add-Check($text, $x, $y, $w, $h) {
        $c = New-Object System.Windows.Forms.CheckBox
        $c.Text = $text
        $c.Location = New-Object System.Drawing.Point($x, $y)
        $c.Size = New-Object System.Drawing.Size($w, $h)
        $c.ForeColor = $th.Text
        $parent.Controls.Add($c)
        return $c
    }

    # ================= TAB: AUDIO =================
    $parent = $tabAudio
    $lblIn = Add-Label 'Input device:' 10 10
    $cbIn = Add-Combo 10 33 560
    $chkLoop = Add-Check 'Loopback capture (ON: input = playback device such as CABLE Input.  OFF: input = recording device such as CABLE Output)' 10 62 560 36

    [void](Add-Label 'Output device (TV / receiver / optical):' 10 104)
    $cbOut = Add-Combo 10 127 560

    [void](Add-Label 'Output mode:' 10 166)
    [void](Add-Label 'DTS rate:' 245 166)
    [void](Add-Label 'AC3 bitrate:' 425 166)
    $cbMode = Add-Combo 10 188 225
    $cbDts  = Add-Combo 245 188 170
    $cbBit  = Add-Combo 425 188 145

    [void](Add-Label 'Latency preset:' 10 226)
    [void](Add-Label 'Stereo -> 5.1 upmix:' 425 226)
    $cbLat = Add-Combo 10 248 405
    $cbUp  = Add-Combo 425 248 145

    $chkSafe = Add-Check 'Override latency preset with custom safe frames:' 10 288 335 24
    $numSafe = New-Object System.Windows.Forms.NumericUpDown
    $numSafe.Location = New-Object System.Drawing.Point(350, 288)
    $numSafe.Size = New-Object System.Drawing.Size(110, 24)
    $numSafe.Minimum = 64
    $numSafe.Maximum = 32768
    $numSafe.Increment = 64
    $numSafe.Value = 512
    $numSafe.BackColor = $th.Field
    $numSafe.ForeColor = $th.Text
    $numSafe.BorderStyle = 'FixedSingle'
    $tabAudio.Controls.Add($numSafe)

    [void](Add-Label 'Other settings - one key=value per line (kept as typed; for new/unknown engine options):' 10 324)
    $txtExtra = New-Object System.Windows.Forms.TextBox
    $txtExtra.Multiline = $true
    $txtExtra.ScrollBars = 'Vertical'
    $txtExtra.Font = New-Object System.Drawing.Font('Consolas', 9)
    $txtExtra.BackColor = $th.Field
    $txtExtra.ForeColor = $th.Text
    $txtExtra.BorderStyle = 'FixedSingle'
    $txtExtra.Location = New-Object System.Drawing.Point(10, 347)
    $txtExtra.Size = New-Object System.Drawing.Size(560, 70)
    $tabAudio.Controls.Add($txtExtra)

    # ================= TAB: EQUALIZER =================
    $parent = $tabEq
    $eqPresets = [ordered]@{
        'Flat'             = @(0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        'Bass boost'       = @(5, 4, 3, 1.5, 0, 0, 0, 0, 0, 0)
        'Treble boost'     = @(0, 0, 0, 0, 0, 0.5, 2, 3.5, 4.5, 5)
        'Voice / dialog'   = @(-2, -2, -1, 0, 1.5, 3, 3, 1.5, 0, -1)
        'Cinema (V shape)' = @(4, 3, 1.5, 0, -1.5, -1.5, 0, 1.5, 3, 4)
        'Warm'             = @(2, 2, 1.5, 1, 0.5, 0, -1, -2, -3, -4)
    }
    $eqFreqText = @('31', '62', '125', '250', '500', '1k', '2k', '4k', '8k', '16k')
    $chkEq = Add-Check 'Enable equalizer' 10 9 190 26
    [void](Add-Label 'Preset:' 215 13)
    $cbEqPreset = Add-Combo 268 9 205
    $btnEqReset = Add-Button 'Reset' 483 5 90
    $eqCurve = $null
    if ($uiOk) {
        $eqCurve = New-Object AC3Curve
        $eqCurve.Location = New-Object System.Drawing.Point(8, 46)
        $eqCurve.Size = New-Object System.Drawing.Size(572, 134)
        $eqCurve.BackColor = $th.Bg
        $tabEq.Controls.Add($eqCurve)
    }
    $lblEqNote = Add-Note '' 10 184 570 18
    $eqSliders = @(); $eqVal = @()
    for ($i = 0; $i -lt 10; $i++) {
        $x = 16 + $i * 56
        $vl = New-Object System.Windows.Forms.Label
        $vl.Text = '0'
        $vl.TextAlign = 'MiddleCenter'
        $vl.ForeColor = $th.Text
        $vl.Location = New-Object System.Drawing.Point(($x - 8), 206)
        $vl.Size = New-Object System.Drawing.Size(52, 16)
        $tabEq.Controls.Add($vl)
        $eqVal += $vl
        if ($uiOk) {
            $sl = New-Object AC3Slider
            $sl.Location = New-Object System.Drawing.Point($x, 226)
            $sl.Size = New-Object System.Drawing.Size(36, 178)
            $sl.BackColor = $th.Bg
        } else {
            $sl = New-Object System.Windows.Forms.NumericUpDown
            $sl.Minimum = -12; $sl.Maximum = 12; $sl.Increment = 0.5; $sl.DecimalPlaces = 1
            $sl.BackColor = $th.Field; $sl.ForeColor = $th.Text
            $sl.Location = New-Object System.Drawing.Point(($x - 8), 300)
            $sl.Size = New-Object System.Drawing.Size(52, 24)
        }
        $tabEq.Controls.Add($sl)
        $eqSliders += $sl
        $fl = New-Object System.Windows.Forms.Label
        $fl.Text = $eqFreqText[$i]
        $fl.TextAlign = 'MiddleCenter'
        $fl.ForeColor = $th.Muted
        $fl.Location = New-Object System.Drawing.Point(($x - 8), 408)
        $fl.Size = New-Object System.Drawing.Size(52, 16)
        $tabEq.Controls.Add($fl)
    }
    [void](Add-Label 'Pre-amp (dB):' 10 442)
    $numPre = New-Object System.Windows.Forms.NumericUpDown
    $numPre.Minimum = -24; $numPre.Maximum = 6; $numPre.Increment = 0.5; $numPre.DecimalPlaces = 1
    $numPre.BackColor = $th.Field; $numPre.ForeColor = $th.Text; $numPre.BorderStyle = 'FixedSingle'
    $numPre.Location = New-Object System.Drawing.Point(100, 438)
    $numPre.Size = New-Object System.Drawing.Size(70, 24)
    $tabEq.Controls.Add($numPre)
    $chkEqAuto = Add-Check 'Auto pre-amp (prevents clipping when boosting)' 190 438 390 26

    $cbEqPreset.Items.Add('(custom)') | Out-Null
    foreach ($pn in $eqPresets.Keys) { [void]$cbEqPreset.Items.Insert($cbEqPreset.Items.Count - 1, $pn) }
    if ($eqSupported) {
        $lblEqNote.Text = 'Changes apply live while audio is playing. Double-click a slider to reset it; mouse wheel and arrow keys fine-tune.'
    } else {
        $lblEqNote.Text = 'This engine.exe has no equalizer yet - settings are saved and start working once you replace it with the updated build.'
        $lblEqNote.ForeColor = $th.Warn
    }

    $eqBandValues = {
        $v = @()
        foreach ($s2 in $eqSliders) { $v += [double]$s2.Value }
        return ,$v
    }
    $eqRefresh = {
        $vals = & $eqBandValues
        for ($i = 0; $i -lt 10; $i++) {
            $g = [double]$vals[$i]
            $eqVal[$i].Text = $(if ($g -gt 0) { '+' + $g.ToString('0.#') } else { $g.ToString('0.#') })
        }
        if ($eqCurve) { $eqCurve.SetState([double[]]$vals, [double]$numPre.Value, $chkEqAuto.Checked, $chkEq.Checked) }
        $match = '(custom)'
        foreach ($k in $eqPresets.Keys) {
            $same = $true
            for ($i = 0; $i -lt 10; $i++) { if ([math]::Abs([double]$eqPresets[$k][$i] - [double]$vals[$i]) -gt 0.01) { $same = $false; break } }
            if ($same) { $match = $k; break }
        }
        $state.EqLoading = $true
        $cbEqPreset.SelectedIndex = $cbEqPreset.FindStringExact($match)
        $state.EqLoading = $false
    }
    $eqTimer = New-Object System.Windows.Forms.Timer
    $eqTimer.Interval = 250
    $saveEq = {
        $eqTimer.Stop()
        try {
            $c = Get-Config
            $c.Eq = $chkEq.Checked
            $c.EqBands = @(& $eqBandValues)
            $c.EqPreamp = [double]$numPre.Value
            $c.EqAuto = $chkEqAuto.Checked
            Write-Config $c
            $live = Write-EqControl $c
            $state.EqDirty = $false
            $run = ((Get-EngineProcs).Count -gt 0)
            if (-not $eqSupported) { $status.Text = 'Equalizer saved. This engine.exe has no equalizer yet - replace it with the updated build.' }
            elseif ($run -and $live) { $status.Text = 'Equalizer applied live.' }
            else { $status.Text = 'Equalizer saved - it is used as soon as the engine starts.' }
        } catch { $status.Text = "Equalizer: $($_.Exception.Message)" }
    }
    $eqChanged = {
        if ($state.EqLoading) { return }
        & $eqRefresh
        $state.EqDirty = $true
        $eqTimer.Stop(); $eqTimer.Start()
    }
    $eqTimer.Add_Tick({ try { & $saveEq } catch {} })
    foreach ($sl in $eqSliders) { $sl.Add_ValueChanged({ & $eqChanged }) }
    $chkEq.Add_CheckedChanged({ & $eqChanged })
    $chkEqAuto.Add_CheckedChanged({ & $eqChanged })
    $numPre.Add_ValueChanged({ & $eqChanged })
    $cbEqPreset.Add_SelectedIndexChanged({
        if ($state.EqLoading) { return }
        $n = [string]$cbEqPreset.SelectedItem
        if (-not $eqPresets.Contains($n)) { return }
        $state.EqLoading = $true
        for ($i = 0; $i -lt 10; $i++) { $eqSliders[$i].Value = [double]$eqPresets[$n][$i] }
        $state.EqLoading = $false
        & $eqChanged
    })
    $btnEqReset.Add_Click({
        $state.EqLoading = $true
        for ($i = 0; $i -lt 10; $i++) { $eqSliders[$i].Value = 0 }
        $numPre.Value = 0
        $chkEqAuto.Checked = $true
        $state.EqLoading = $false
        & $eqChanged
    })
    $loadEq = {
        $c0 = Get-Config
        $state.EqLoading = $true
        $chkEq.Checked = [bool]$c0.Eq
        for ($i = 0; $i -lt 10; $i++) { $eqSliders[$i].Value = [double]$c0.EqBands[$i] }
        $numPre.Value = [decimal][math]::Max(-24.0, [math]::Min(6.0, [double]$c0.EqPreamp))
        $chkEqAuto.Checked = [bool]$c0.EqAuto
        $state.EqLoading = $false
        & $eqRefresh
    }

    # ================= TAB: DEVICES =================
    $parent = $tabDev
    $lblMod = Add-Note '' 10 8 560 34
    $btnModule = Add-Button 'Install / locate audio module...' 10 44 230
    $chkAuto = Add-Check 'Switch Windows default devices when the engine starts' 10 84 560 24
    $chkComm = Add-Check 'Also switch the Default Communications device (Teams, Discord, calls)' 10 110 560 24
    $chkRestore = Add-Check 'Restore my previous devices when the engine stops / the app exits' 10 136 560 24
    $lblPairHdr = Add-Label 'Playback endpoint that feeds the selected recording input:' 10 168
    $cbPair = Add-Combo 10 189 560
    $lblPairNote = Add-Note '' 10 217 560 34
    $chkRec = Add-Check 'Also switch the default RECORDING device to the cable (only when loopback is OFF)' 10 254 560 24
    $lblRecWarn = Add-Note 'Warning: apps that use the default microphone (Discord, Zoom, OBS...) would record the cable instead of your real microphone while the engine runs. Leave this OFF unless you need it.' 28 278 540 34
    $lblRecWarn.ForeColor = $th.Bad
    $chkRecover = Add-Check 'Auto-recover: restart the engine when the output device comes back (TV on / HDMI replug) or after the PC wakes from sleep' 10 316 560 36
    $chkStall = Add-Check 'Experimental: restart if audio is playing but the engine seems frozen (no CPU activity)' 10 354 560 24
    $btnSwitch = Add-Button 'Switch now'            10  390 120
    $btnRestoreD = Add-Button 'Restore now'         140 390 120
    $btnShowDef = Add-Button 'Show current defaults' 270 390 160

    # ================= TAB: LEVELS =================
    $parent = $tabLevels
    $lblLvlInfo = Add-Note 'Select this tab to start measuring.' 10 8 560 36
    $lvlNames = @('Front L', 'Front R', 'Center', 'LFE', 'Surround L', 'Surround R', 'Back L', 'Back R')
    $lvlLabels = @(); $lvlBars = @(); $lvlVals = @()
    for ($i = 0; $i -lt 8; $i++) {
        $y = 52 + $i * 33
        $lb = New-Object System.Windows.Forms.Label
        $lb.Text = $lvlNames[$i]
        $lb.Location = New-Object System.Drawing.Point(10, ($y + 3))
        $lb.Size = New-Object System.Drawing.Size(85, 20)
        $lb.ForeColor = $th.Text
        $tabLevels.Controls.Add($lb)
        $pb = New-LevelBar
        $pb.Minimum = 0; $pb.Maximum = 100
        $pb.Location = New-Object System.Drawing.Point(100, ($y + 3))
        $pb.Size = New-Object System.Drawing.Size(370, 16)
        $tabLevels.Controls.Add($pb)
        $vl = New-Object System.Windows.Forms.Label
        $vl.Text = '-'
        $vl.Location = New-Object System.Drawing.Point(480, ($y + 3))
        $vl.Size = New-Object System.Drawing.Size(90, 20)
        $vl.ForeColor = $th.Muted
        $tabLevels.Controls.Add($vl)
        $lvlLabels += $lb; $lvlBars += $pb; $lvlVals += $vl
    }
    [void](Add-Note ("Peak levels of what your apps send into the cable, measured by Windows (scale -60 dB to 0 dB). Real 5.1 content lights several rows; plain stereo lights only Front L/R - the stereo-to-5.1 upmix happens inside the engine, so it is not shown here. A '-' means the cable does not provide that channel (set CABLE Input to 5.1 in Windows Sound).") 10 322 560 80)

    # ================= TAB: PROFILES =================
    $parent = $tabProf
    $lbProf = New-Object System.Windows.Forms.ListBox
    $lbProf.Location = New-Object System.Drawing.Point(10, 10)
    $lbProf.Size = New-Object System.Drawing.Size(560, 250)
    $lbProf.BackColor = $th.Field
    $lbProf.ForeColor = $th.Text
    $lbProf.BorderStyle = 'FixedSingle'
    $tabProf.Controls.Add($lbProf)
    $btnProfSave = Add-Button 'Save current settings as profile...' 10 272 230
    $btnProfApply = Add-Button 'Apply selected' 250 272 150
    $btnProfDel = Add-Button 'Delete selected' 410 272 160
    [void](Add-Note ("A profile stores the engine settings from your last Save && Restart (input, output, mode, rates, latency, upmix, loopback and the paired playback endpoint). Typical use: one profile per TV - 'Living room LG', 'Bedroom TV'. Profiles also appear in the tray menu for one-click switching.") 10 316 560 80)

    # ================= TAB: STARTUP =================
    $parent = $tabStart
    $chkStartup = Add-Check 'Run at Windows startup (tray icon + engine)' 10 15 560 24
    $chkSuper = Add-Check 'Supervisor: keep the engine running - restart it automatically if it stops or crashes (runs supervisor.vbs alongside the engine)' 10 45 560 40
    $lblStart = Add-Note 'Open this tab to scan startup entries...' 10 100 560 150
    $lblStart.Font = New-Object System.Drawing.Font('Consolas', 8.5)
    $lblStart.ForeColor = $th.Text
    $btnApplyStart = Add-Button 'Apply startup options' 10 262 200
    [void](Add-Note ("Run at startup: the tray icon starts at logon, starts the engine, and REPLACES the engine's own auto-start entries listed above, so nothing starts twice. Untick it and nothing starts at logon.`r`n`r`n" +
        "Supervisor: while ticked, supervisor.vbs is kept running next to the engine and revives it if it stops. Unticked: the engine is not restarted automatically - you only get a notification.`r`n`r`n" +
        "These options are applied with the button above (they are not part of Save && Restart).") 10 310 560 140)

    # ================= TAB: TOOLS =================
    $parent = $tabTools
    $btnProbe = Add-Button 'Test AC3/DTS outputs'      10  15 275
    $btnHelp  = Add-Button 'Engine options (help)'     295 15 275
    $btnTest  = Add-Button 'Test configuration (10 s)' 10  60 275
    $btnLog   = Add-Button 'View engine log'           295 60 275
    $btnMon   = Add-Button 'Check input signal'        10  105 275
    $btnSound = Add-Button 'Windows sound settings'    295 105 275
    $btnOpen  = Add-Button 'Open config file'          10  150 275
    $btnCC    = Add-Button 'Open Control Center'       295 150 275
    $btnGuide = Add-Button 'What do these mean?'       10  195 275
    $btnSwLog = Add-Button 'View switcher log'         295 195 275
    $btnExitApp = Add-Button 'Exit tray app'           10  240 275

    # ================= bottom (always visible) =================
    $parent = $f
    $status = New-Object System.Windows.Forms.Label
    $status.Location = New-Object System.Drawing.Point(196, 500)
    $status.Size = New-Object System.Drawing.Size(588, 44)
    $status.ForeColor = $th.Muted
    $f.Controls.Add($status)

    $btnSave    = Add-Button 'Save && Start' 196 554 150 -Primary
    $btnStop    = Add-Button 'Stop engine'   356 554 110
    $btnRefresh = Add-Button 'Refresh devices' 476 554 120
    $btnClose   = Add-Button 'Close'         689 554 95

    # --- tooltips
    $tip.SetToolTip($chkLoop, 'Keep this consistent with the Input choice. Default for this engine version: ON with CABLE Input.')
    $tip.SetToolTip($cbMode, 'DTS needs a TV/receiver that accepts DTS. If you get silence, switch back to Dolby Digital.')
    $tip.SetToolTip($cbDts, 'Only used in DTS mode. full = 1536 kbps, half = 768 kbps.')
    $tip.SetToolTip($cbBit, 'Only used in Dolby Digital mode. 640 kbps = best, 448 kbps = lighter.')
    $tip.SetToolTip($cbLat, 'Lower = less delay but more risk of crackles. balanced is recommended.')
    $tip.SetToolTip($cbUp, 'surround = turn stereo into 5.1. off = leave stereo alone. Real 5.1 is unaffected.')
    $tip.SetToolTip($cbPair, 'Virtual cables have a recording end and a playback end that are linked inside the driver. Pick the playback end that belongs to the recording input you chose.')
    $tip.SetToolTip($btnProbe, 'Runs engine --probe: shows which outputs accept the compressed stream.')
    $tip.SetToolTip($btnHelp, 'Runs engine --help: every option your engine version supports.')
    $tip.SetToolTip($btnSound, 'Opens Windows Sound: set CABLE Input to 5.1 via Configure.')
    $tip.SetToolTip($btnMon, 'Runs engine --mon for a few seconds. Play something first.')
    $tip.SetToolTip($btnTest, 'Stops the engine for ~10 s, runs it once and shows its real messages and plain-language fixes.')
    $tip.SetToolTip($btnLog, 'Shows the latest lines of the engine log file.')
    $tip.SetToolTip($btnSave, 'Saves the settings on the Audio tab and starts the engine (or restarts it if it is already running).')
    $tip.SetToolTip($btnStop, 'Force-stops the supervisor and the engine and keeps them stopped until you press Save && Start.')
    $tip.SetToolTip($btnExitApp, 'Closes the tray icon (asks whether to stop the engine too).')
    $tip.SetToolTip($btnCC, 'Starts control_center.exe from the engine folder. Do not use it at the same time as this window.')

    # --- static lists
    foreach ($m in $ModeItems) { [void]$cbMode.Items.Add($m) }
    foreach ($m in $DtsItems)  { [void]$cbDts.Items.Add($m) }
    foreach ($m in $LatItems)  { [void]$cbLat.Items.Add($m) }
    foreach ($m in $UpmixItems){ [void]$cbUp.Items.Add($m) }
    foreach ($b in $BitrateList) { [void]$cbBit.Items.Add("$b kbps") }

    # --- helper scriptblocks
    $updateStates = {
        $mode = Get-Token $cbMode.SelectedItem
        $cbDts.Enabled = ($mode -ieq 'dts')
        $cbBit.Enabled = ($mode -ieq 'ac3')
        $cbUp.Enabled  = ($mode -ine 'pcm')
        $numSafe.Enabled = $chkSafe.Checked
    }

    $fillInput = {
        param($current)
        if ($chkLoop.Checked) {
            $lblIn.Text = 'Input device (playback device, captured by loopback):'
            Fill-Combo $cbIn $state.Dev.Out $current $null
        } else {
            $lblIn.Text = 'Input device (recording device):'
            Fill-Combo $cbIn $state.Dev.In $current $null
        }
    }

    $fillOutput = {
        param($current)
        $names = @($state.Dev.Out | Where-Object { $_ -notmatch '^CABLE ' })
        Fill-Combo $cbOut $names $current $AutoText
    }

    $updateModule = {
        if (Initialize-AudioModule -Force) {
            $lblMod.Text = 'Audio module: AudioDeviceCmdlets is loaded - device switching and level meters are available.'
            $lblMod.ForeColor = $th.Good
            $btnModule.Visible = $false
        } else {
            $lblMod.Text = "Audio module NOT found. Copy AudioDeviceCmdlets.dll into the folder of this program ($SelfDir) and reopen this window, or install it from the PowerShell Gallery with the button below."
            $lblMod.ForeColor = $th.Bad
            $btnModule.Visible = $true
        }
    }

    $updatePair = {
        $loop = $chkLoop.Checked
        $cbPair.Visible = (-not $loop)
        $lblPairHdr.Visible = (-not $loop)
        $inName = [string]$cbIn.SelectedItem
        if ($loop) {
            $lblPairNote.Text = "Loopback is ON: the input device itself ('$inName') becomes the default playback device - nothing else to choose."
            return
        }
        $names = @(Get-PlaybackNames)
        $auto = Get-PairedPlayback $inName $names
        $cbPair.Items.Clear()
        [void]$cbPair.Items.Add('(auto-detect by name)')
        foreach ($n in $names) { [void]$cbPair.Items.Add($n) }
        $saved = ''
        if ($inName -and $script:Settings.PairMap.ContainsKey($inName)) { $saved = [string]$script:Settings.PairMap[$inName] }
        if ($saved) {
            if (-not (Select-Match $cbPair $saved)) { [void]$cbPair.Items.Add($saved); $cbPair.SelectedIndex = $cbPair.Items.Count - 1 }
        } else { $cbPair.SelectedIndex = 0 }
        if ($auto) { $lblPairNote.Text = "Auto-detected pairing for '$inName':  $auto" }
        else { $lblPairNote.Text = "No automatic match found for '$inName' - please choose the playback endpoint manually." }
    }

    $loadAudio = {
        $c0 = Get-Config
        $state.Loading = $true
        $chkLoop.Checked = [bool]$c0.Loopback
        & $fillInput $c0.In
        & $fillOutput $c0.Out
        Select-Token $cbMode $c0.Mode
        Select-Token $cbDts $c0.DtsRate
        Select-Token $cbLat $c0.Latency
        Select-Token $cbUp $c0.Upmix
        $kb = [int][math]::Round($c0.Bitrate / 1000)
        $bi = -1
        for ($i = 0; $i -lt $cbBit.Items.Count; $i++) { if ([string]$cbBit.Items[$i] -eq "$kb kbps") { $bi = $i } }
        if ($bi -lt 0) { [void]$cbBit.Items.Add("$kb kbps"); $bi = $cbBit.Items.Count - 1 }
        $cbBit.SelectedIndex = $bi
        if ($c0.Safe) {
            $chkSafe.Checked = $true
            $numSafe.Value = [math]::Min([math]::Max([decimal]$c0.Safe, $numSafe.Minimum), $numSafe.Maximum)
        } else { $chkSafe.Checked = $false }
        $txtExtra.Text = ($c0.Extra -join "`r`n")
        & $updateStates
        $state.Loading = $false
    }

    $loadDevices = {
        $st = Get-Settings
        $script:Settings = $st
        $state.Loading = $true
        $chkAuto.Checked = [bool]$st.AutoSwitch
        $chkComm.Checked = [bool]$st.SwitchComms
        $chkRestore.Checked = [bool]$st.RestoreOnStop
        $chkRec.Checked = [bool]$st.SwitchRecording
        $chkRecover.Checked = [bool]$st.AutoRecover
        $chkStall.Checked = [bool]$st.StallDetect
        $state.Loading = $false
        & $updateModule
        & $updatePair
    }

    $saveDevices = {
        $vAuto = $chkAuto.Checked; $vComm = $chkComm.Checked; $vRest = $chkRestore.Checked
        $vRec = $chkRec.Checked; $vRecover = $chkRecover.Checked; $vStall = $chkStall.Checked
        $vLoop = $chkLoop.Checked
        $inName = [string]$cbIn.SelectedItem
        $vPair = ''
        if ((-not $vLoop) -and ($cbPair.SelectedIndex -gt 0)) { $vPair = [string]$cbPair.SelectedItem }
        [void](Update-Settings {
            param($s)
            $s.AutoSwitch = $vAuto; $s.SwitchComms = $vComm; $s.RestoreOnStop = $vRest
            $s.SwitchRecording = $vRec; $s.AutoRecover = $vRecover; $s.StallDetect = $vStall
            if ((-not $vLoop) -and $inName) {
                if ($vPair) { $s.PairMap[$inName] = $vPair } else { [void]$s.PairMap.Remove($inName) }
            }
        })
    }

    $refreshProfiles = {
        $lbProf.Items.Clear()
        foreach ($p in @((Get-Settings).Profiles)) { [void]$lbProf.Items.Add([string]$p.Name) }
    }

    # --- initial load
    & $loadAudio
    & $loadDevices
    & $refreshProfiles

    $trayLnk0 = Join-Path ([Environment]::GetFolderPath('Startup')) $TrayLnkName
    $chkStartup.Checked = (Test-Path $trayLnk0)
    $chkSuper.Checked = [bool]$script:Settings.Supervise

    $status.Text = "Config: $Conf"
    & $loadEq

    $refreshState = {
        $run = ((Get-EngineProcs).Count -gt 0)
        $mon = $script:Mon
        if ($run) { Set-Pill $pill 'Engine running' $th.Good }
        elseif ($mon -and (-not $mon.Healthy)) { Set-Pill $pill 'Engine stopped (problem)' $th.Bad }
        else { Set-Pill $pill 'Engine stopped' $th.Muted }
        $want = $(if ($run) { 'Save && Restart' } else { 'Save && Start' })
        if ($btnSave.Text -ne $want) { $btnSave.Text = $want }
    }
    & $refreshState
    $stateTimer = New-Object System.Windows.Forms.Timer
    $stateTimer.Interval = 1500
    $stateTimer.Add_Tick({ try { & $refreshState } catch {} })
    $stateTimer.Start()

    # --- level meter timer
    $meterTick = {
        $dev = $state.MeterDev
        if (-not $dev) { return }
        $pk = Get-Peaks ([string]$dev.ID)
        $n = $(if ($pk) { $pk.Length } else { 0 })
        if ($n -ne $state.LastN) {
            $state.LastN = $n
            $lblLvlInfo.Text = "Measuring: $($dev.Name)  -  the cable currently provides $n channel(s)."
        }
        for ($i = 0; $i -lt 8; $i++) {
            $has = ($pk -and ($i -lt $pk.Length))
            $v = 0.0
            if ($has) { $v = [double]$pk[$i] }
            $disp = [math]::Max($v, ([double]$state.Smooth[$i]) * 0.82)
            $state.Smooth[$i] = $disp
            $pct = 0
            $txt = '-'
            if ($has) {
                if ($disp -gt 0.00001) {
                    $db = 20 * [math]::Log10($disp)
                    $pct = [int][math]::Max(0, [math]::Min(100, ($db + 60) * 100 / 60))
                    $txt = ('{0:N0} dB' -f $db)
                } else { $txt = '-inf dB' }
            }
            $lvlBars[$i].Value = $pct
            $lvlVals[$i].Text = $txt
            $lvlLabels[$i].Enabled = $has
        }
    }
    $meterTimer = New-Object System.Windows.Forms.Timer
    $meterTimer.Interval = 70
    $meterTimer.Add_Tick({ try { & $meterTick } catch {} })

    # --- events
    $cbMode.Add_SelectedIndexChanged({ & $updateStates })
    $chkSafe.Add_CheckedChanged({ & $updateStates })
    $chkLoop.Add_CheckedChanged({
        if ($state.Loading) { return }
        $state.Loading = $true
        & $fillInput ''
        $state.Loading = $false
        & $updatePair
        $status.Text = 'Input list changed - pick the matching input device (e.g. CABLE Input for loopback ON, CABLE Output for OFF).'
    })
    $cbIn.Add_SelectedIndexChanged({ if (-not $state.Loading) { & $updatePair } })

    $chkAuto.Add_CheckedChanged({
        if ($state.Loading) { return }
        if ($chkAuto.Checked -and (-not (Initialize-AudioModule))) {
            [void](Offer-AudioModule)
            & $updateModule
            & $updatePair
        }
    })
    $btnModule.Add_Click({
        [void](Offer-AudioModule)
        & $updateModule
        & $updatePair
    })

    $onPage = {
        param($sel)
        if ($sel -eq $tabLevels) {
            $state.LastN = -1
            $state.MeterDev = $null
            if (Initialize-AudioModule) {
                $state.MeterDev = Get-TargetPlaybackDevice
                if ($state.MeterDev) { $lblLvlInfo.Text = "Measuring: $($state.MeterDev.Name)" }
                else { $lblLvlInfo.Text = 'No playback endpoint found for the selected input - see the Devices tab.' }
            } else {
                $lblLvlInfo.Text = 'The audio module is not available - install it on the Devices tab to enable the meters.'
            }
            $meterTimer.Start()
        } else {
            $meterTimer.Stop()
        }
        if (($sel -eq $tabStart) -and (-not $state.StartScanned)) {
            $state.StartScanned = $true
            $lblStart.Text = 'Scanning startup entries (can take a few seconds)...'
            $f.Refresh()
            $lblStart.Text = Format-StartupInfo (Get-StartupInfo)
        }
        if ($sel -eq $tabDev) { & $updateModule; & $updatePair }
    }
    $showPage = {
        param($idx)
        for ($i = 0; $i -lt $pages.Count; $i++) {
            $on = ($i -eq $idx)
            $pages[$i].Visible = $on
            $navBtns[$i].BackColor = $(if ($on) { $th.NavOn } else { $th.Side })
            $navBtns[$i].ForeColor = $(if ($on) { $th.Accent } else { $th.Text })
        }
        & $onPage $pages[$idx]
    }
    foreach ($nb2 in $navBtns) { $nb2.Add_Click({ & $showPage ([int]$this.Tag) }) }

    $btnSwitch.Add_Click({
        & $saveDevices
        $status.Text = 'Switching...'
        $f.Refresh()
        $status.Text = Switch-ToCable 'manual (settings)'
    })
    $btnRestoreD.Add_Click({
        $status.Text = Restore-Defaults 'manual (settings)'
    })
    $btnShowDef.Add_Click({
        if (-not (Initialize-AudioModule)) { $status.Text = 'Audio module not available.'; return }
        $cd = Get-CurrentDefaults
        $sv = (Get-Settings).Saved
        $L = @(
            "CURRENT WINDOWS DEFAULTS",
            "  Playback (default)         : $($cd.PlayName)",
            "  Playback (communications)  : $($cd.PlayCommName)",
            "  Recording (default)        : $($cd.RecName)",
            "  Recording (communications) : $($cd.RecCommName)",
            "",
            "SAVED BY THIS APP (to restore later)",
            "  Switched by this app : $($sv.Active)",
            "  Previous playback id : $($sv.PlayId)",
            "  Previous comm. id    : $($sv.PlayCommId)",
            "  Previous recording id: $($sv.RecId)"
        )
        Show-Text 'Windows default audio devices' ($L -join "`r`n")
    })

    $btnProfSave.Add_Click({
        $name = Prompt-Text 'Save profile' 'Profile name (e.g. Living room LG):' ''
        if ($name) {
            Save-Profile $name
            & $refreshProfiles
            $status.Text = "Profile saved: $name (from the last Save && Restart)."
        }
    })
    $btnProfApply.Add_Click({
        $sel = [string]$lbProf.SelectedItem
        if (-not $sel) { $status.Text = 'Select a profile first.'; return }
        $status.Text = "Applying profile: $sel ..."
        $f.Refresh()
        $r = Apply-Profile $sel
        & $loadAudio
        & $loadDevices
        $err = Verify-AfterRestart
        if ($err) { $script:Mon.LastErr = $err; $status.Text = "PROBLEM: $($err.Title)"; Show-ErrorDetails $err }
        else { $status.Text = "Profile applied: $sel. $r" }
    })
    $btnProfDel.Add_Click({
        $sel = [string]$lbProf.SelectedItem
        if (-not $sel) { $status.Text = 'Select a profile first.'; return }
        Remove-Profile $sel
        & $refreshProfiles
        $status.Text = "Profile deleted: $sel"
    })

    $btnApplyStart.Add_Click({
        try {
            $status.Text = 'Scanning startup entries...'
            $f.Refresh()
            $info = Get-StartupInfo
            if ($info.Entries.Count -gt 0) {
                $names = ($info.Entries | ForEach-Object { '- ' + $_.Display }) -join "`n"
                $ans = [System.Windows.Forms.MessageBox]::Show("These existing auto-start entries of the engine will be removed (this app takes over startup):`n`n$names`n`nContinue?", 'AC3 Encoder Switcher', 'YesNo', 'Question')
                if ($ans -ne 'Yes') { $status.Text = 'Cancelled.'; return }
            }
            $status.Text = 'Applying startup options...'
            $f.Refresh()
            $rep = Apply-StartupOptions $chkStartup.Checked $chkSuper.Checked
            $lblStart.Text = Format-StartupInfo (Get-StartupInfo)
            $status.Text = 'Startup options applied.'
            Show-Text 'Startup options applied' $rep
        } catch {
            $status.Text = "Error: $($_.Exception.Message)"
        }
    })

    $btnRefresh.Add_Click({
        $status.Text = 'Reading devices...'
        $f.Refresh()
        $curIn = [string]$cbIn.SelectedItem
        $curOut = $(if ($cbOut.SelectedItem -eq $AutoText) { '' } else { [string]$cbOut.SelectedItem })
        $state.Dev = Get-Devices
        $script:AudioCache.Time = [datetime]::MinValue
        $script:TargetCache.Time = [datetime]::MinValue
        $state.Loading = $true
        & $fillInput $curIn
        & $fillOutput $curOut
        $state.Loading = $false
        & $updatePair
        $status.Text = 'Device list refreshed.'
    })

    $btnSave.Add_Click({
        try {
            $extra = @()
            foreach ($line in $txtExtra.Lines) {
                $t = $line.Trim()
                if ($t -eq '') { continue }
                if ($t -notmatch '^[#;]' -and $t -notmatch '^[A-Za-z0-9_\-]+\s*=') {
                    $status.Text = "Other settings: '$t' is not in key=value form."
                    return
                }
                $extra += $t
            }
            $c = Get-Config
            $c.In = [string]$cbIn.SelectedItem
            $c.Out = $(if ($cbOut.SelectedItem -eq $AutoText) { '' } else { [string]$cbOut.SelectedItem })
            $c.Loopback = $chkLoop.Checked
            $c.Mode = (Get-Token $cbMode.SelectedItem).ToLower()
            $c.DtsRate = (Get-Token $cbDts.SelectedItem).ToLower()
            $c.Latency = (Get-Token $cbLat.SelectedItem).ToLower()
            $c.Upmix = [string]$cbUp.SelectedItem
            $c.Bitrate = ([int]([string]$cbBit.SelectedItem -replace '\D', '')) * 1000
            $c.Safe = $(if ($chkSafe.Checked) { [int]$numSafe.Value } else { $null })
            $c.Extra = $extra
            Write-Config $c
            & $saveDevices
            $script:TargetCache.Time = [datetime]::MinValue
            Log-Event 'Settings saved from the dialog.'
            $status.Text = 'Saved. Restarting engine...'
            $f.Refresh()
            $r = Restart-Engine
            $sw = Switch-ToCable 'settings saved'
            $status.Text = "Saved. $r Checking for problems..."
            $f.Refresh()
            $err = Verify-AfterRestart
            if ($err) {
                $script:Mon.LastErr = $err
                $status.Text = "PROBLEM: $($err.Title)"
                Show-ErrorDetails $err
            } else {
                $status.Text = "Saved. $r No problems detected.`nAudio devices: $sw"
            }
        } catch {
            $status.Text = "Error: $($_.Exception.Message)"
        }
    })

    $btnProbe.Add_Click({
        $status.Text = 'Probing outputs (this can take a few seconds)...'
        $f.Refresh()
        $t = Invoke-Engine '--probe' 30000
        $status.Text = 'Probe finished.'
        Show-Text 'engine --probe : outputs that accept a compressed stream' $t
    })

    $btnHelp.Add_Click({
        $t = Invoke-Engine '--help'
        Show-Text 'engine --help : options supported by this version' $t
    })

    $btnSound.Add_Click({ Start-Process 'mmsys.cpl' })

    $btnMon.Add_Click({
        $status.Text = 'Checking input for a few seconds - play some audio now...'
        $f.Refresh()
        $t = Invoke-Engine '--mon --duration 5' 12000
        $status.Text = 'Input check finished.'
        Show-Text 'engine --mon : what the engine receives' $t
    })

    $btnTest.Add_Click({
        $status.Text = 'Testing configuration - audio is interrupted for about 10 seconds...'
        $f.Refresh()
        $t = Test-Config
        $status.Text = 'Test finished. Engine restored.'
        Show-Text 'Configuration test result' $t
    })

    $btnLog.Add_Click({
        $tail = Read-LogTail 80
        if ($tail) {
            Show-Text "Engine log - $($tail.Path)" ($tail.Lines -join "`r`n")
        } else {
            Show-Text 'Engine log' "No engine log file was found.`r`n`r`nThe engine only writes a log when started with --log.`r`nUse 'Test configuration' to see the engine's messages directly."
        }
    })

    $btnSwLog.Add_Click({
        if (Test-Path $SwitcherLog) { Show-Text "Switcher log - $SwitcherLog" ((Get-Content -Path $SwitcherLog -Tail 250) -join "`r`n") }
        else { Show-Text 'Switcher log' 'No switcher log yet.' }
    })

    $btnStop.Add_Click({
        $status.Text = 'Stopping engine...'
        $f.Refresh()
        $r = Stop-EngineNow
        $others = @(Get-Process -Name engine -ErrorAction SilentlyContinue)
        if ($others.Count -gt 0) {
            $paths = ($others | ForEach-Object { try { $_.Path } catch { '(unknown path)' } }) -join "`n"
            $ans = [System.Windows.Forms.MessageBox]::Show("Another engine.exe is still running:`n`n$paths`n`nStop it too?", 'AC3 Encoder Switcher', 'YesNo', 'Question')
            if ($ans -eq 'Yes') { $others | Stop-Process -Force -ErrorAction SilentlyContinue; $r += ' Other engine.exe stopped.' }
        }
        $status.Text = "$r`nIt stays stopped until you press Save & Start."
    })

    $btnExitApp.Add_Click({
        $r = Exit-App 'ask'
        if ($r -eq 'cancel') { return }
        if ($script:TrayActive) { $f.Close() } else { $status.Text = $r }
    })

    $btnCC.Add_Click({ Open-ControlCenter })
    $btnGuide.Add_Click({ Show-Text 'What the settings mean' (Get-GuideText) })
    $btnOpen.Add_Click({ Start-Process notepad.exe -ArgumentList "`"$Conf`"" })
    $btnClose.Add_Click({ $f.Close() })

    $f.Add_FormClosed({
        try { $stateTimer.Stop(); $stateTimer.Dispose() } catch {}
        try {
            if ($state.EqDirty) { & $saveEq }
            $eqTimer.Stop(); $eqTimer.Dispose()
        } catch {}
        $meterTimer.Stop()
        $meterTimer.Dispose()
        if ($script:MeterReady) { try { [AC3Meter]::Release() } catch {} }
    })

    & $showPage 0
    $f.Add_Shown({ $f.TopMost = $true; $f.TopMost = $false; $f.Activate() })
    [void]$f.ShowDialog()
    $f.Dispose()
}

# ---------------------------------------------------------------- single instance
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\AC3EncoderSwitcherTray', [ref]$created)
if (-not $created) {
    if (-not $Quiet) { Show-Settings }
    exit 0
}

# ---------------------------------------------------------------- tray icon
function New-TrayIcon($color, $char) {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.TextRenderingHint = 'AntiAlias'
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.FillEllipse((New-Object System.Drawing.SolidBrush($color)), 1, 1, 30, 30)
    $font = New-Object System.Drawing.Font('Segoe UI', 15, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
    $g.DrawString($char, $font, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF(0, 0, 32, 32)), $sf)
    $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
$iconOk  = New-TrayIcon ([System.Drawing.Color]::FromArgb(0, 120, 215)) '3'
$iconErr = New-TrayIcon ([System.Drawing.Color]::FromArgb(200, 30, 30)) '!'

$ni = New-Object System.Windows.Forms.NotifyIcon
$ni.Icon = $iconOk
$ni.Text = 'AC3 Encoder - OK'
$ni.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$ni.ContextMenuStrip = $menu

function Set-TrayState($ok, $tipText) {
    $ni.Icon = $(if ($ok) { $iconOk } else { $iconErr })
    $t = [string]$tipText
    if ($t.Length -gt 60) { $t = $t.Substring(0, 60) }
    $ni.Text = $t
}

function Report-Problem($head, $e) {
    $m = $script:Mon
    $m.Healthy = $false
    Set-TrayState $false ("AC3 Encoder - PROBLEM: " + $e.Title)
    $now = Get-Date
    $key = $e.Title
    if ($m.Reported.ContainsKey($key) -and (($now - $m.Reported[$key]).TotalMinutes -lt 5)) { return }
    $m.Reported[$key] = $now
    $fixFirst = (($e.Fix -split "`r?`n")[0])
    $body = $e.Title + "`n" + $fixFirst + "`n(click for details)"
    if ($body.Length -gt 250) { $body = $body.Substring(0, 247) + '...' }
    $ni.ShowBalloonTip(10000, $head, $body, 'Error')
}

function Do-AutoRestart($reason) {
    $m = $script:Mon
    $now = Get-Date
    if (($now - $m.LastAuto).TotalSeconds -lt 60) { Log-Event "Auto-restart skipped (rate limit): $reason"; return }
    $m.LastAuto = $now
    Log-Event "Auto-restart: $reason"
    $r = Restart-Engine
    [void](Switch-ToCable 'auto-restart')
    $ni.ShowBalloonTip(5000, 'AC3 Encoder', "Engine restarted automatically.`n$reason", 'Info')
}

function Check-Health {
    $m = $script:Mon
    $now = Get-Date
    $script:Settings = Get-Settings
    $set = $script:Settings
    $running = ((Get-EngineProcs).Count -gt 0)
    $m.Tick = $m.Tick + 1

    # --- sleep / resume detection (a long gap between ticks)
    if ($m.LastTick -and (($now - $m.LastTick).TotalSeconds -gt 30)) {
        $m.ResumeAt = $now
        $m.Suppress = $now.AddSeconds(15)
        Log-Event ("System resume detected (no tick for {0} s)" -f [int](($now - $m.LastTick).TotalSeconds))
    }
    $m.LastTick = $now

    # --- engine deliberately stopped by the user: leave it alone
    if ($set.UserStopped) {
        if ($running) {
            [void](Update-Settings { param($s) $s.UserStopped = $false })   # started again by the user
            $set = $script:Settings
        } else {
            $m.DownTicks = $m.DownTicks + 1
            $m.Switched = $false
            $m.WasRunning = $false
            $m.CrashArmed = $false
            if ($set.RestoreOnStop -and $set.Saved.Active) { [void](Restore-Defaults 'engine stopped by user') }
            return
        }
    }

    # The engine has been seen running: from now on its disappearance counts as a crash.
    # (An engine that was never started in this session, or was stopped by you, is never reported.)
    if ($running) { $m.CrashArmed = $true }

    # --- supervision / startup duty
    if ($now -ge $m.Suppress) {
        if ($set.Supervise) {
            if (($now - $m.LastEnsure).TotalSeconds -ge 30) {
                $sf = Find-Supervisor
                $need = $(if ($sf) { (Get-SupervisorProcs).Count -eq 0 } else { -not $running })
                if ($need) {
                    $m.LastEnsure = $now
                    Log-Event 'Supervision: starting supervisor/engine.'
                    Ensure-EngineRunning
                    $m.Suppress = $now.AddSeconds(15)
                    $m.StartupDone = $true
                    return
                }
            }
        } elseif ($Quiet -and -not $m.StartupDone) {
            $m.StartupDone = $true
            if (-not $running) {
                Log-Event 'Startup: starting engine.'
                Start-EngineDirect
                $m.Suppress = $now.AddSeconds(15)
                return
            }
        }
        $m.StartupDone = $true
    }

    if ($running) { $m.DownTicks = 0 } else { $m.DownTicks = $m.DownTicks + 1 }

    # --- keep Windows' default audio devices in step with the engine
    if ($set.AutoSwitch -and (-not $script:AudioReady) -and (-not $m.ModuleWarned)) {
        if (-not (Initialize-AudioModule)) {
            $m.ModuleWarned = $true
            Log-Event 'Audio switching unavailable: AudioDeviceCmdlets not found.'
            $ni.ShowBalloonTip(8000, 'AC3 Encoder', "Audio device switching is off: AudioDeviceCmdlets was not found.`nCopy AudioDeviceCmdlets.dll next to the program or open Settings > Devices.", 'Warning')
        }
    }
    if ($running) {
        if (-not $m.Switched) {
            $m.Switched = $true
            if ($set.AutoSwitch -and $script:AudioReady) {
                $r = Switch-ToCable 'engine running'
                if ($r -like 'Switched*') { $ni.ShowBalloonTip(3000, 'AC3 Encoder', $r, 'Info') }
            }
        }
    } elseif (($now -ge $m.Suppress) -and ($m.DownTicks -ge 4)) {
        if ($set.RestoreOnStop -and $set.Saved.Active) {
            $r = Restore-Defaults 'engine stopped'
            if ($r -like 'Restored*') { $ni.ShowBalloonTip(3000, 'AC3 Encoder', "Engine stopped.`n$r", 'Info') }
        }
        $m.Switched = $false
    }

    # --- auto-recover: wake from sleep, output device returning, frozen engine
    if ($set.AutoRecover -and ($now -ge $m.Suppress)) {
        if ($m.ResumeAt -and (($now - $m.ResumeAt).TotalSeconds -ge 10)) {
            $m.ResumeAt = $null
            if ($running) { Do-AutoRestart 'PC woke from sleep'; return }
        }
        if (($m.Tick % 3) -eq 0) {
            $cfgc = Get-Config
            if ($cfgc.Out) {
                $present = Test-OutputPresent $cfgc.Out
                $was = $m.OutPresent
                $m.OutPresent = $present
                if (($null -ne $was) -and $was -and (-not $present)) {
                    Log-Event "Output device disappeared: $($cfgc.Out)"
                } elseif (($null -ne $was) -and (-not $was) -and $present -and $running) {
                    Do-AutoRestart "Output device is back: $($cfgc.Out)"
                    return
                }
            }
        }
    }
    if ($set.StallDetect -and $running -and ($now -ge $m.Suppress)) {
        try {
            $proc = Get-EngineProcs | Select-Object -First 1
            $peak = -1.0
            $dev = Get-TargetPlaybackDevice
            if ($dev) {
                $pk = Get-Peaks ([string]$dev.ID)
                if ($pk) { $peak = [double](($pk | Measure-Object -Maximum).Maximum) }
            }
            $m.StallHist += @{ Cpu = $proc.TotalProcessorTime.TotalMilliseconds; Peak = $peak; ProcId = $proc.Id }
            if ($m.StallHist.Count -gt 4) { $m.StallHist = @($m.StallHist[($m.StallHist.Count - 4)..($m.StallHist.Count - 1)]) }
            if ($m.StallHist.Count -eq 4) {
                $h = $m.StallHist
                $allSig = $true
                foreach ($e in $h) { if ($e.Peak -lt 0.01) { $allSig = $false } }
                if ($allSig -and ($h[0].ProcId -eq $h[3].ProcId) -and (($h[3].Cpu - $h[0].Cpu) -lt 5)) {
                    $m.StallHist = @()
                    Do-AutoRestart 'audio is playing but the engine looks frozen (no CPU activity)'
                    return
                }
            }
        } catch {}
    } else { $m.StallHist = @() }

    # --- problem detection
    $needTicks = 1
    if ((-not $running) -and ((Get-SupervisorProcs).Count -gt 0)) { $needTicks = 3 }

    $text = Read-NewLog
    $found = @()
    if ($text) { $found = @(Analyze-Text $text) }

    # Notify only about an engine that was started and then failed.
    if (($found.Count -gt 0) -and ($running -or $m.CrashArmed)) {
        $e = $found[$found.Count - 1]
        $m.LastErr = $e
        Log-Event "Engine problem: $($e.Title) | $($e.Raw)"
        Report-Problem 'Audio engine problem' $e
    }
    elseif ($m.CrashArmed -and (-not $running) -and ($now -ge $m.Suppress) -and ($m.DownTicks -ge $needTicks)) {
        $m.CrashArmed = $false      # report each crash once; re-armed when the engine runs again
        $e = $null
        if ($m.LastErr -and (($now - $m.LastErr.Time).TotalSeconds -lt 120)) { $e = $m.LastErr }
        if (-not $e) {
            $e = @{ Title = 'Audio engine stopped working'; Raw = ''; Time = $now
                    Fix = "The engine process is not running.`r`nOpen 'Settings' and press 'Test configuration' to see the exact error, or press 'Save & Start'." }
            $m.LastErr = $e
            Log-Event 'Engine stopped working (process not running).'
        }
        Report-Problem 'Audio engine stopped working' $e
    }
    elseif ($running -and (-not $m.Healthy) -and $m.LastErr -and (($now - $m.LastErr.Time).TotalSeconds -gt 30)) {
        $m.Healthy = $true
        Set-TrayState $true 'AC3 Encoder - OK'
    }
    if ($m.Healthy) {
        $tt = $(if ($running) { 'AC3 Encoder - running' } else { 'AC3 Encoder - engine stopped' })
        if ($ni.Text -ne $tt) { Set-TrayState $true $tt }
    }
    $m.WasRunning = $running
}

function Apply-Change($label, [scriptblock]$change) {
    try {
        $cfg = Get-Config
        & $change $cfg
        Write-Config $cfg
        $r = Restart-Engine
        $err = Verify-AfterRestart
        if ($err) {
            $script:Mon.LastErr = $err
            Report-Problem "Switch failed: $label" $err
        } else {
            $script:Mon.Healthy = $true
            Set-TrayState $true 'AC3 Encoder - OK'
            [void](Switch-ToCable "switch: $label")
            $ni.ShowBalloonTip(3000, 'AC3 Encoder', "$label`n$r", 'Info')
        }
    } catch {
        $ni.ShowBalloonTip(5000, 'AC3 Encoder', "Error: $($_.Exception.Message)", 'Error')
    }
}

function Add-EssentialMenuItems {
    [void]$menu.Items.Add('-')
    $st = $menu.Items.Add('Settings...')
    $st.Add_Click({ Show-Settings })
    $stp = $menu.Items.Add('Stop engine (force)')
    $stp.Add_Click({
        $r = Stop-EngineNow
        $ni.ShowBalloonTip(3000, 'AC3 Encoder', $r, 'Info')
    })
    $rs = $menu.Items.Add('Start / restart engine')
    $rs.Add_Click({
        $r = Restart-Engine
        [void](Switch-ToCable 'manual restart')
        $ni.ShowBalloonTip(2500, 'AC3 Encoder', $r, 'Info')
    })
    [void]$menu.Items.Add('-')
    $ex = $menu.Items.Add('Exit tray icon')
    $ex.Add_Click({ [void](Exit-App 'ask') })
}

function Build-Menu {
    $menu.Items.Clear()
    try {
        $cfg = Get-Config
        $set = Get-Settings
        $dev = Get-CachedDevices

        # --- status
        $eng = $(if ((Get-EngineProcs).Count -gt 0) { 'running' } elseif ($set.UserStopped) { 'stopped by you' } else { 'NOT running' })
        $s1 = $menu.Items.Add("Engine: $eng")
        $s1.Enabled = $false
        if ($script:AudioReady) {
            $cd = Get-CurrentDefaults -Cached
            $s2 = $menu.Items.Add("Windows playback: " + $cd.PlayName)
            $s2.Enabled = $false
        }
        $e0 = $script:Mon.LastErr
        if (-not ($script:Mon.Healthy -or -not $e0)) {
            $stI = $menu.Items.Add("PROBLEM: " + $e0.Title)
            $stI.Add_Click({ Show-ErrorDetails })
            $stD = $menu.Items.Add('Show problem details...')
            $stD.Add_Click({ Show-ErrorDetails })
        }
        [void]$menu.Items.Add('-')

        # --- output devices
        $h = $menu.Items.Add('Output device:')
        $h.Enabled = $false
        foreach ($d in $dev.Out) {
            if ($d -match '^CABLE ') { continue }
            $it = $menu.Items.Add($d)
            $it.Tag = $d
            $it.Checked = ($cfg.Out -ieq $d)
            $it.Add_Click({ param($s, $e)
                $name = [string]$s.Tag
                Apply-Change "Output: $name" { param($c) $c.Out = $name }
            })
        }
        $auto = $menu.Items.Add($AutoText)
        $auto.Checked = (-not $cfg.Out)
        $auto.Add_Click({ Apply-Change 'Output: Auto S/PDIF' { param($c) $c.Out = '' } })
        $rl = $menu.Items.Add('Refresh device list')
        $rl.Add_Click({ [void](Get-CachedDevices -Refresh); $ni.ShowBalloonTip(2000, 'AC3 Encoder', 'Device list refreshed.', 'Info') })

        # --- output mode
        [void]$menu.Items.Add('-')
        $h2 = $menu.Items.Add('Output mode:')
        $h2.Enabled = $false
        foreach ($mi in $ModeItems) {
            $tok = Get-Token $mi
            $it = $menu.Items.Add($mi)
            $it.Tag = $tok
            $it.Checked = ($cfg.Mode -ieq $tok)
            $it.Add_Click({ param($s, $e)
                $mode = [string]$s.Tag
                Apply-Change "Mode: $mode" { param($c) $c.Mode = $mode }
            })
        }
    } catch { Log-Event "Menu error (devices/modes): $($_.Exception.Message)" }

    # --- profiles
    try {
        $profs = @((Get-Settings).Profiles)
        if ($profs.Count -gt 0) {
            [void]$menu.Items.Add('-')
            $pm = New-Object System.Windows.Forms.ToolStripMenuItem('Profiles')
            foreach ($p in $profs) {
                $pi = New-Object System.Windows.Forms.ToolStripMenuItem([string]$p.Name)
                $pi.Tag = [string]$p.Name
                $pi.Add_Click({ param($s, $e)
                    $pn = [string]$s.Tag
                    try {
                        $r = Apply-Profile $pn
                        $err = Verify-AfterRestart
                        if ($err) { $script:Mon.LastErr = $err; Report-Problem "Profile failed: $pn" $err }
                        else { $script:Mon.Healthy = $true; Set-TrayState $true 'AC3 Encoder - OK'; $ni.ShowBalloonTip(3000, 'AC3 Encoder', "Profile: $pn`n$r", 'Info') }
                    } catch { $ni.ShowBalloonTip(5000, 'AC3 Encoder', "Error: $($_.Exception.Message)", 'Error') }
                })
                [void]$pm.DropDownItems.Add($pi)
            }
            [void]$menu.Items.Add($pm)
        }
    } catch { Log-Event "Menu error (profiles): $($_.Exception.Message)" }

    # --- audio actions
    try {
        [void]$menu.Items.Add('-')
        $sw = $menu.Items.Add('Switch Windows audio to the cable now')
        $sw.Add_Click({ $r = Switch-ToCable 'manual'; $ni.ShowBalloonTip(3000, 'AC3 Encoder', $r, 'Info') })
        $rsd = $menu.Items.Add('Restore my previous audio devices')
        $rsd.Add_Click({ $r = Restore-Defaults 'manual'; $ni.ShowBalloonTip(3000, 'AC3 Encoder', $r, 'Info') })
        $ccI = $menu.Items.Add('Open Control Center')
        $ccI.Add_Click({ Open-ControlCenter })
    } catch { Log-Event "Menu error (actions): $($_.Exception.Message)" }

    # always present, even if something above failed
    Add-EssentialMenuItems
}

function Exit-App([string]$mode) {
    # mode: ask | keep | stop.  Returns 'cancel', 'exited' or a message.
    if (-not $script:TrayActive) {
        # settings-only instance: ask the running tray instance to exit
        try {
            $h = [System.Threading.EventWaitHandle]::OpenExisting('Local\AC3EncoderSwitcherExit')
            [void]$h.Set()
            return 'Asked the running tray icon to exit.'
        } catch { return 'No running tray icon was found.' }
    }
    $running = ((Get-EngineProcs).Count -gt 0)
    $sv = (Get-Settings).Saved
    if (($mode -eq 'ask') -and ($running -or $sv.Active)) {
        $q = "Exit the tray icon.`n`nYes = also stop the engine and restore your previous audio devices`nNo = exit only (the engine keeps running)`nCancel = stay"
        $ans = [System.Windows.Forms.MessageBox]::Show($q, 'AC3 Encoder Switcher', 'YesNoCancel', 'Question')
        if ($ans -eq 'Cancel') { return 'cancel' }
        $mode = $(if ($ans -eq 'Yes') { 'stop' } else { 'keep' })
    }
    if ($mode -eq 'stop') { [void](Stop-EngineNow) }
    Log-Event 'Tray exited.'
    $script:ExitRequested = $true
    try { $timer.Stop(); $exitTimer.Stop() } catch {}
    if ($script:MeterReady) { try { [AC3Meter]::Release() } catch {} }
    $ni.Visible = $false
    $ni.Dispose()
    [System.Windows.Forms.Application]::Exit()
    return 'exited'
}

$ni.Add_BalloonTipClicked({ if (-not $script:Mon.Healthy) { Show-ErrorDetails } })

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 5000
$timer.Add_Tick({ try { Check-Health } catch { Log-Event "Health check error: $($_.Exception.Message)" } })

# lets a second instance (settings window) ask this tray icon to exit
$script:ExitEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, 'Local\AC3EncoderSwitcherExit')
$exitTimer = New-Object System.Windows.Forms.Timer
$exitTimer.Interval = 1000
$exitTimer.Add_Tick({ try { if ($script:ExitEvent.WaitOne(0)) { [void](Exit-App 'ask') } } catch {} })

$script:TrayActive = $true
[void](Update-Settings { param($s) $s.UserStopped = $false })   # new session: engine is wanted again
try { [void](Get-CachedDevices) } catch {}                      # prime the device list so the menu opens fast

Log-Event 'Switcher started.'
$menu.Add_Opening({ try { Build-Menu } catch { Log-Event "Menu error: $($_.Exception.Message)"; try { Add-EssentialMenuItems } catch {} } })
$ni.Add_DoubleClick({ Show-Settings })
$timer.Start()
$exitTimer.Start()

if (-not $Quiet) { Show-Settings }

if (-not $script:ExitRequested) { [System.Windows.Forms.Application]::Run() }
