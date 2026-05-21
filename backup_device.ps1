<#
.SYNOPSIS
    Backup / restore Android device info (Cipherlab RK96 hwver fields) via adb.

.DESCRIPTION
    export        : Read fields from a connected userdebug device, save to exported_xml/<SN>-YYMMDD_HHmmss.xml.
    import <xml>  : Read XML, write fields back to device.
    verify <xml>  : Compare XML vs current device values (no writes).
    All actions verify XML <-> device after operating.

.PARAMETER Action
    export | import | verify

.PARAMETER XmlPath
    Required for import / verify. For export, output path is optional and
    defaults to exported_xml/<SN>-YYMMDD_HHmmss.xml next to this script.

.PARAMETER ConfigFile
    Path to fields config (default: device_fields.conf next to this script).

.PARAMETER DeviceSerial
    Optional. The adb serial of the target device. If omitted and multiple
    devices are attached, user is prompted to pick.

.EXAMPLE
    backup_device.bat export
    backup_device.bat import PCT1234567-260521_153045.xml
    backup_device.bat verify PCT1234567-260521_153045.xml -DeviceSerial ABCDEF
#>

param(
    [Parameter(Position = 0)]
    [string]$Action,

    [Parameter(Position = 1)]
    [string]$XmlPath,

    [string]$ConfigFile,

    [string]$DeviceSerial
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ConfigFile) {
    $ConfigFile = Join-Path $ScriptDir 'device_fields.conf'
}

function Show-Usage {
    Write-Host @"
backup_device.ps1 - Cipherlab (RK96) hwver backup/restore tool

USAGE
  backup_device.bat <action> [options]

ACTIONS
  export                  Read fields from device, save exported_xml/<SN>-YYMMDD_HHmmss.xml
  import  <xml_path>      Write fields from XML back to device
  verify  <xml_path>      Compare XML vs device, no writes

EXAMPLES
  backup_device.bat export
  backup_device.bat export -XmlPath D:\backups\unit01.xml
  backup_device.bat export -DeviceSerial 1234567890ABCDEF
  backup_device.bat import PCT1234567-260521_153045.xml
  backup_device.bat verify PCT1234567-260521_153045.xml

OPTIONS
  -XmlPath       <path>      XML file path (positional for import/verify)
  -ConfigFile    <path>      Custom field config (default: device_fields.conf)
  -DeviceSerial  <serial>    adb serial when multiple devices are attached

EXIT CODES
  0  ok                       1  completed with warnings/mismatch
  2  adb not in PATH          3  device error (not connected / unauthorized)
  4  config file error        5  xml file error
  6  device is NOT userdebug/eng build
"@
}

$ValidActions = @('export', 'import', 'verify')
if (-not $Action) {
    Show-Usage
    exit 0
}
if ($ValidActions -notcontains $Action.ToLower()) {
    Write-Host "[FAIL] Unknown action: '$Action'" -ForegroundColor Red
    Write-Host ''
    Show-Usage
    exit 1
}
$Action = $Action.ToLower()

# --- logging ---
$script:LogPath = $null
$script:LogTimestamp = $null

function Add-LogLine {
    param([string]$Line)
    if ($script:LogPath) {
        Add-Content -LiteralPath $script:LogPath -Value $Line -Encoding UTF8
    }
}

function Start-LogFile {
    param([string]$InitialSn)
    $logsDir = Join-Path $ScriptDir 'logs'
    if (-not (Test-Path -LiteralPath $logsDir)) {
        New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
    }
    $safe = if ($InitialSn) { $InitialSn -replace '[\\/:*?"<>|]', '_' } else { 'PENDING' }
    $script:LogTimestamp = Get-Date -Format 'MMdd_HHmmss'
    $script:LogPath = Join-Path $logsDir "${safe}-${Action}-$($script:LogTimestamp).txt"
    $header = @(
        '=== backup_device.ps1 ===',
        "Started   : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
        "Action    : $Action",
        "XmlPath   : $XmlPath",
        "Config    : $ConfigFile",
        "LogFile   : $script:LogPath",
        '----------'
    )
    Set-Content -LiteralPath $script:LogPath -Value $header -Encoding UTF8
}

function Update-LogSn {
    param([string]$Sn)
    if (-not $Sn -or -not $script:LogPath) { return }
    $safe = $Sn -replace '[\\/:*?"<>|]', '_'
    $dir = Split-Path -Parent $script:LogPath
    $newPath = Join-Path $dir "${safe}-${Action}-$($script:LogTimestamp).txt"
    if ($newPath -eq $script:LogPath) { return }
    if (Test-Path -LiteralPath $newPath) {
        Add-LogLine "[INFO] Wanted to rename log to '$newPath' but it exists; keeping current name."
        return
    }
    Move-Item -LiteralPath $script:LogPath -Destination $newPath
    $script:LogPath = $newPath
    Add-LogLine "[INFO] Log file renamed for SN=$Sn"
}

function Write-Info { param($Msg) Write-Host "[INFO] $Msg" -ForegroundColor Cyan;   Add-LogLine "[INFO] $Msg" }
function Write-Ok   { param($Msg) Write-Host "[ OK ] $Msg" -ForegroundColor Green;  Add-LogLine "[ OK ] $Msg" }
function Write-Warn { param($Msg) Write-Host "[WARN] $Msg" -ForegroundColor Yellow; Add-LogLine "[WARN] $Msg" }
function Write-Err  { param($Msg) Write-Host "[FAIL] $Msg" -ForegroundColor Red;    Add-LogLine "[FAIL] $Msg" }

function Test-Adb {
    if (-not (Get-Command adb.exe -ErrorAction SilentlyContinue)) {
        Write-Err "adb not found in PATH. Install Android Platform-Tools and retry."
        exit 2
    }
}

function Get-DeviceList {
    $out = & adb.exe devices 2>&1
    $devs = @()
    foreach ($line in $out) {
        $s = [string]$line
        if ($s -match '^([\w\.\:\-]+)\s+device$') { $devs += $Matches[1] }
    }
    return ,$devs
}

function Select-Device {
    param([string]$Preferred)
    $devs = Get-DeviceList
    if ($devs.Count -eq 0) {
        Write-Err "No authorized device. Check 'adb devices'."
        exit 3
    }
    if ($Preferred) {
        if ($devs -contains $Preferred) { return $Preferred }
        Write-Err "Requested serial '$Preferred' not in connected list."
        exit 3
    }
    if ($devs.Count -eq 1) { return $devs[0] }
    Write-Info "Multiple devices connected:"
    for ($i = 0; $i -lt $devs.Count; $i++) {
        Write-Host ("  [{0}] {1}" -f ($i + 1), $devs[$i])
    }
    $sel = Read-Host "Pick number"
    $n = 0
    if (-not [int]::TryParse($sel, [ref]$n) -or $n -lt 1 -or $n -gt $devs.Count) {
        Write-Err "Invalid selection."
        exit 3
    }
    return $devs[$n - 1]
}

function Read-Config {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Err "Config file not found: $Path"
        exit 4
    }
    $fields = @()
    foreach ($raw in (Get-Content -LiteralPath $Path)) {
        $line = $raw.Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        $parts = $line -split '\|'
        $name  = $parts[0].Trim()
        if (-not $name) { continue }
        $read  = if ($parts.Count -ge 2 -and $parts[1].Trim()) { $parts[1].Trim() } else { "hwver get $name" }
        $write = if ($parts.Count -ge 3 -and $parts[2].Trim()) { $parts[2].Trim() } else { "hwver set $name {value}" }
        $fields += [pscustomobject]@{
            Name     = $name
            ReadCmd  = $read
            WriteCmd = $write
        }
    }
    if ($fields.Count -eq 0) {
        Write-Err "No fields in config: $Path"
        exit 4
    }
    return ,$fields
}

# Invoke adb shell and capture stdout + stderr separately; strip CR.
function Invoke-AdbShell {
    param([string]$Serial, [string]$ShellCmd)
    $errFile = [System.IO.Path]::GetTempFileName()
    try {
        $stdout = & adb.exe -s $Serial shell $ShellCmd 2>$errFile
        $stderr = ''
        if (Test-Path -LiteralPath $errFile) {
            $stderr = Get-Content -LiteralPath $errFile -Raw -ErrorAction SilentlyContinue
            if ($null -eq $stderr) { $stderr = '' }
        }
        $text = if ($stdout -is [array]) { ($stdout -join "`n") } else { [string]$stdout }
        $text   = ($text   -replace "`r", '').Trim()
        $stderr = ($stderr -replace "`r", '').Trim()
        return [pscustomobject]@{
            Stdout   = $text
            Stderr   = $stderr
            ExitCode = $LASTEXITCODE
        }
    } finally {
        Remove-Item -LiteralPath $errFile -ErrorAction SilentlyContinue
    }
}

function Read-DeviceField {
    param([string]$Serial, [pscustomobject]$Field)
    $r = Invoke-AdbShell -Serial $Serial -ShellCmd $Field.ReadCmd

    # Heuristic error detection: stderr non-empty or stdout matches common errors.
    $errMarkers = 'command not found|permission denied|no such|inaccessible|not supported|unknown command|error'
    $hasErr = $false
    $errMsg = ''
    if ($r.Stderr) {
        $hasErr = $true
        $errMsg = $r.Stderr
    } elseif ($r.Stdout -and ($r.Stdout -match "(?i)$errMarkers")) {
        $hasErr = $true
        $errMsg = $r.Stdout
    } elseif ($r.ExitCode -and $r.ExitCode -ne 0) {
        $hasErr = $true
        $errMsg = "exit code $($r.ExitCode)"
    }

    if ($hasErr) {
        return [pscustomobject]@{ Value = ''; Status = 'error'; Error = $errMsg }
    }
    if ([string]::IsNullOrWhiteSpace($r.Stdout)) {
        return [pscustomobject]@{ Value = ''; Status = 'empty'; Error = $null }
    }

    # hwver echoes the key with the value, e.g. "sn_PCT1234567", "wifimac=AA:BB:..",
    # "pcbsn: PCB-001". Strip the field's own name from the front so only the
    # real value is stored / written back.
    $prefixPattern = "^$([regex]::Escape($Field.Name))[\s_=:]+"
    $value = ($r.Stdout -replace $prefixPattern, '').Trim()

    if ([string]::IsNullOrWhiteSpace($value)) {
        return [pscustomobject]@{ Value = ''; Status = 'empty'; Error = $null }
    }
    return [pscustomobject]@{ Value = $value; Status = 'ok'; Error = $null }
}

function Write-DeviceField {
    param([string]$Serial, [pscustomobject]$Field, [string]$Value)
    # Quote the value to handle spaces; escape any embedded double quotes.
    $escaped = $Value -replace '"', '\"'
    $cmd = $Field.WriteCmd -replace '\{value\}', "`"$escaped`""
    $r = Invoke-AdbShell -Serial $Serial -ShellCmd $cmd
    $combined = (@($r.Stdout, $r.Stderr) | Where-Object { $_ }) -join ' | '
    $errMarkers = 'permission denied|not supported|unknown|invalid|error|fail'
    $bad = $false
    if ($r.Stderr) { $bad = $true }
    elseif ($r.ExitCode -and $r.ExitCode -ne 0) { $bad = $true }
    elseif ($r.Stdout -and ($r.Stdout -match "(?i)$errMarkers")) { $bad = $true }
    return [pscustomobject]@{ Ok = (-not $bad); Output = $combined }
}

function Test-UserdebugBuild {
    param([string]$Serial)
    $btype = (Invoke-AdbShell -Serial $Serial -ShellCmd 'getprop ro.build.type').Stdout
    $bver  = (Invoke-AdbShell -Serial $Serial -ShellCmd 'getprop ro.build.display.id').Stdout
    $dbg   = (Invoke-AdbShell -Serial $Serial -ShellCmd 'getprop ro.debuggable').Stdout
    Write-Info "Device build:  $bver"
    Write-Info "  ro.build.type = '$btype'   ro.debuggable = '$dbg'"

    if (-not $btype) {
        Write-Err "Could not read ro.build.type — device unresponsive or adb broken."
        exit 6
    }
    if ($btype -ne 'userdebug' -and $btype -ne 'eng') {
        Write-Err "Device is a '$btype' build, NOT userdebug/eng."
        Write-Err "This script requires 'adb root', which production (user) builds reject."
        Write-Err "Flash a userdebug image and retry."
        exit 6
    }
    Write-Ok "Build is '$btype' — adb root supported."
}

function Get-DeviceSn {
    param([string]$Serial, [array]$Fields)
    $snField = $Fields | Where-Object { $_.Name -eq 'sn' } | Select-Object -First 1
    if ($snField) {
        $r = Read-DeviceField -Serial $Serial -Field $snField
        if ($r.Status -eq 'ok') { return $r.Value }
        return ''
    }
    $r = Invoke-AdbShell -Serial $Serial -ShellCmd 'hwver get sn'
    if ($r.Stderr -or [string]::IsNullOrWhiteSpace($r.Stdout)) { return '' }
    if ($r.Stdout -match '(?i)error|not found|permission') { return '' }
    return $r.Stdout
}

function Ensure-AdbRoot {
    param([string]$Serial)
    Write-Info "Requesting adb root on $Serial ..."
    $out = & adb.exe -s $Serial root 2>&1
    $joined = ($out | ForEach-Object { [string]$_ }) -join "`n"
    if ($joined -match '(?i)cannot run as root|production build') {
        Write-Warn "adb root rejected: $joined"
        Write-Warn "Continuing without root — writes may fail if device is not userdebug."
        return
    }
    & adb.exe -s $Serial wait-for-device 2>&1 | Out-Null
    Start-Sleep -Milliseconds 500
}

function Save-Xml {
    param([System.Xml.XmlDocument]$Doc, [string]$Path)
    $settings = New-Object System.Xml.XmlWriterSettings
    $settings.Indent = $true
    $settings.IndentChars = '  '
    $settings.Encoding = New-Object System.Text.UTF8Encoding($false)  # no BOM
    $writer = [System.Xml.XmlWriter]::Create($Path, $settings)
    try { $Doc.Save($writer) } finally { $writer.Close() }
}

function Export-DeviceInfo {
    param([string]$Serial, [array]$Fields, [string]$TargetPath)

    Write-Info "Reading $($Fields.Count) field(s) from device $Serial ..."
    $results = [ordered]@{}
    $warnings = New-Object System.Collections.Generic.List[string]

    foreach ($f in $Fields) {
        $r = Read-DeviceField -Serial $Serial -Field $f
        switch ($r.Status) {
            'ok'    { Write-Ok "$($f.Name) = $($r.Value)" }
            'empty' {
                Write-Warn "$($f.Name): empty value"
                $warnings.Add("$($f.Name): empty") | Out-Null
            }
            'error' {
                Write-Warn "$($f.Name): read error -> $($r.Error)"
                $warnings.Add("$($f.Name): $($r.Error)") | Out-Null
            }
        }
        $results[$f.Name] = $r
    }

    # Decide SN / output filename.
    $sn = ''
    if ($results.Contains('sn') -and $results['sn'].Status -eq 'ok') {
        $sn = $results['sn'].Value
    }
    if (-not $TargetPath) {
        if (-not $sn) {
            $sn = "UNKNOWN_$($Serial -replace '[^\w]', '_')"
            Write-Warn "SN unavailable, fallback SN used: $sn"
        }
        $safeSn = $sn -replace '[\\/:*?"<>|]', '_'
        $stamp = Get-Date -Format 'yyMMdd_HHmmss'
        $exportDir = Join-Path $ScriptDir 'exported_xml'
        if (-not (Test-Path -LiteralPath $exportDir)) {
            New-Item -ItemType Directory -Path $exportDir -Force | Out-Null
        }
        $TargetPath = Join-Path $exportDir "$safeSn-$stamp.xml"
    }

    # Build XML document.
    $doc = New-Object System.Xml.XmlDocument
    $decl = $doc.CreateXmlDeclaration('1.0', 'UTF-8', $null)
    [void]$doc.AppendChild($decl)
    $root = $doc.CreateElement('device_info')
    [void]$root.SetAttribute('sn', $sn)
    [void]$root.SetAttribute('adb_serial', $Serial)
    [void]$root.SetAttribute('exported_at', (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
    [void]$doc.AppendChild($root)

    $fieldsEl = $doc.CreateElement('fields')
    [void]$root.AppendChild($fieldsEl)
    foreach ($f in $Fields) {
        $r = $results[$f.Name]
        $el = $doc.CreateElement($f.Name)
        $el.InnerText = $r.Value
        [void]$el.SetAttribute('status', $r.Status)
        if ($r.Error) { [void]$el.SetAttribute('error', $r.Error) }
        [void]$fieldsEl.AppendChild($el)
    }

    if ($warnings.Count -gt 0) {
        $wEl = $doc.CreateElement('warnings')
        foreach ($w in $warnings) {
            $wi = $doc.CreateElement('warning')
            $wi.InnerText = $w
            [void]$wEl.AppendChild($wi)
        }
        [void]$root.AppendChild($wEl)
    }

    Save-Xml -Doc $doc -Path $TargetPath
    Write-Ok "Exported -> $TargetPath"

    # Verify: re-read fresh from device and compare against saved XML.
    Write-Info "Verifying XML <-> device ..."
    $savedDoc = New-Object System.Xml.XmlDocument
    $savedDoc.Load($TargetPath)
    $savedFields = $savedDoc.SelectSingleNode('/device_info/fields')

    $mismatch = New-Object System.Collections.Generic.List[string]
    foreach ($f in $Fields) {
        $node = $savedFields.SelectSingleNode($f.Name)
        $xmlVal = if ($node) { $node.InnerText } else { '' }
        $fresh = Read-DeviceField -Serial $Serial -Field $f
        $devVal = $fresh.Value
        if ($xmlVal -ne $devVal) {
            $mismatch.Add("$($f.Name): xml='$xmlVal' device='$devVal'") | Out-Null
        }
    }
    if ($mismatch.Count -eq 0) {
        Write-Ok "Verification passed."
    } else {
        Write-Warn "Verification mismatches ($($mismatch.Count)):"
        foreach ($m in $mismatch) { Write-Warn "  $m" }
    }

    if ($warnings.Count -gt 0 -or $mismatch.Count -gt 0) { return 1 }
    return 0
}

function Import-DeviceInfo {
    param([string]$Serial, [array]$Fields, [string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Err "XML not found: $Path"
        exit 5
    }
    $doc = New-Object System.Xml.XmlDocument
    try { $doc.Load($Path) } catch {
        Write-Err "Failed to parse XML: $_"
        exit 5
    }
    $fieldsNode = $doc.SelectSingleNode('/device_info/fields')
    if (-not $fieldsNode) {
        Write-Err "Invalid XML: missing /device_info/fields."
        exit 5
    }

    Ensure-AdbRoot -Serial $Serial

    Write-Info "Writing fields to device $Serial ..."
    $writeFails = New-Object System.Collections.Generic.List[string]
    $skipped    = New-Object System.Collections.Generic.List[string]
    $written    = New-Object System.Collections.Generic.HashSet[string]

    foreach ($f in $Fields) {
        $node = $fieldsNode.SelectSingleNode($f.Name)
        if (-not $node) {
            Write-Warn "$($f.Name): missing in XML, skipping"
            $skipped.Add($f.Name) | Out-Null
            continue
        }
        $status = $node.GetAttribute('status')
        $val = $node.InnerText
        if ($status -and $status -ne 'ok') {
            Write-Warn "$($f.Name): XML status='$status', skipping"
            $skipped.Add($f.Name) | Out-Null
            continue
        }
        if ([string]::IsNullOrWhiteSpace($val)) {
            Write-Warn "$($f.Name): XML value empty, skipping"
            $skipped.Add($f.Name) | Out-Null
            continue
        }
        $w = Write-DeviceField -Serial $Serial -Field $f -Value $val
        if ($w.Ok) {
            Write-Ok "$($f.Name) <- $val"
            [void]$written.Add($f.Name)
        } else {
            Write-Err "$($f.Name): write failed -> $($w.Output)"
            $writeFails.Add("$($f.Name): $($w.Output)") | Out-Null
        }
    }

    # Verify: re-read each field present in XML and compare.
    Write-Info "Verifying device <-> XML ..."
    $mismatch = New-Object System.Collections.Generic.List[string]
    $verified = 0
    foreach ($f in $Fields) {
        $node = $fieldsNode.SelectSingleNode($f.Name)
        if (-not $node) { continue }
        $status = $node.GetAttribute('status')
        $expected = $node.InnerText
        if (($status -and $status -ne 'ok') -or [string]::IsNullOrWhiteSpace($expected)) { continue }

        $fresh = Read-DeviceField -Serial $Serial -Field $f
        $actual = if ($fresh.Status -eq 'ok') { $fresh.Value } else { "<$($fresh.Status)>" }
        if ($expected -eq $actual) {
            Write-Ok "$($f.Name) verified = $actual"
            $verified++
        } else {
            Write-Err "$($f.Name): MISMATCH expected='$expected' actual='$actual'"
            $mismatch.Add("$($f.Name): expected='$expected' actual='$actual'") | Out-Null
        }
    }

    Write-Info ("Summary — written: {0}, skipped: {1}, write_fail: {2}, verified: {3}, mismatch: {4}" -f `
        $written.Count, $skipped.Count, $writeFails.Count, $verified, $mismatch.Count)

    if ($writeFails.Count -eq 0 -and $mismatch.Count -eq 0) {
        Write-Ok "Import & verification passed."
        return 0
    }
    Write-Err "Import completed with issues."
    return 1
}

function Confirm-DeviceInfo {
    param([string]$Serial, [array]$Fields, [string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Err "XML not found: $Path"
        exit 5
    }
    $doc = New-Object System.Xml.XmlDocument
    $doc.Load($Path)
    $fieldsNode = $doc.SelectSingleNode('/device_info/fields')
    if (-not $fieldsNode) {
        Write-Err "Invalid XML: missing /device_info/fields."
        exit 5
    }
    Write-Info "Comparing $Path <-> device $Serial ..."
    $diff = New-Object System.Collections.Generic.List[string]
    $match = 0
    foreach ($f in $Fields) {
        $node = $fieldsNode.SelectSingleNode($f.Name)
        if (-not $node) {
            Write-Warn "$($f.Name): missing in XML"
            continue
        }
        $expected = $node.InnerText
        $fresh = Read-DeviceField -Serial $Serial -Field $f
        $actual = if ($fresh.Status -eq 'ok') { $fresh.Value } else { "<$($fresh.Status)>" }
        if ($expected -eq $actual) {
            Write-Ok "$($f.Name) = $actual"
            $match++
        } else {
            Write-Err "$($f.Name): xml='$expected' device='$actual'"
            $diff.Add($f.Name) | Out-Null
        }
    }
    Write-Info "Match: $match, Differ: $($diff.Count)"
    if ($diff.Count -eq 0) { return 0 }
    return 1
}

# ---- main ----
$exitCode = 0
try {
    Start-LogFile -InitialSn ''
    Test-Adb
    $Fields = Read-Config -Path $ConfigFile
    $Serial = Select-Device -Preferred $DeviceSerial
    Test-UserdebugBuild -Serial $Serial

    $DeviceSn = Get-DeviceSn -Serial $Serial -Fields $Fields
    if ($DeviceSn) {
        Update-LogSn -Sn $DeviceSn
    } else {
        Write-Warn "Device SN unreadable; log file keeps PENDING name."
    }

    switch ($Action) {
        'export' {
            $exitCode = Export-DeviceInfo -Serial $Serial -Fields $Fields -TargetPath $XmlPath
        }
        'import' {
            if (-not $XmlPath) { Write-Err "import requires <xml_path>"; $exitCode = 1; break }
            $exitCode = Import-DeviceInfo -Serial $Serial -Fields $Fields -Path $XmlPath
        }
        'verify' {
            if (-not $XmlPath) { Write-Err "verify requires <xml_path>"; $exitCode = 1; break }
            $exitCode = Confirm-DeviceInfo -Serial $Serial -Fields $Fields -Path $XmlPath
        }
    }
} finally {
    if ($script:LogPath) {
        Add-LogLine '----------'
        Add-LogLine "Finished  : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        Add-LogLine "ExitCode  : $exitCode"
        Write-Host "[INFO] Log saved: $script:LogPath" -ForegroundColor Cyan
    }
}
exit $exitCode
