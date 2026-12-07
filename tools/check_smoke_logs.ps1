<#
.SYNOPSIS
    run_smoke log gate: fail when a log carries a failure signal, or an expected log is missing.

.DESCRIPTION
    Whitelist mode. The expected log set is derived from the step table in run_smoke.bat:
    every step that redirects to "%TEMP%\<name>.log" contributes one expected log, minus
    the steps listed in -SkipSteps (the FAST tier skips). Files outside that set are
    ignored on purpose: a stray "%TEMP%\smoke_rogue.log" must not turn the gate red,
    while a missing expected log must.

    Per expected log (UTF-8, read-only):
      a) "SCRIPT ERROR"
      b) regex "RESULT\s+FAIL"
      c) regex "FAILED\s+[1-9]"
      d) regex "[1-9]\d*\s+fails?\b" not followed by "=0" / ":0", or "fails=N" with N >= 1
      e) regex "RESULT\s*[:<fullwidth colon>]\s*FAIL"
      f) missing file or empty file -> BAD, with the step number
    0 fails / fails=0 is fine.

    Output: "BAD  <file>:<line>  <text>" per hit; otherwise
    "LOGCHECK: OK (<N> suite logs + <M> assertion steps)".

    -ExpectedLogs overrides the derived set (comma separated). Used by the reverse tests
    that prove the whitelist ignores stray files and catches missing ones.

.PARAMETER SkipSteps
    Comma separated step numbers that do not run in this tier, e.g. "6,44,50,51,64".

.PARAMETER TotalSteps
    Steps executed by this run. Only feeds the "assertion steps" count; derived from the
    step table minus -SkipSteps when omitted.

.PARAMETER TierQuick
    QUICK tier: derive the expected set from ALWAYS_STEPS in run_smoke.bat instead of
    from "all steps minus SkipSteps". Step numbers and denominators stay /105.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\check_smoke_logs.ps1 -LogDir "%TEMP%" -SkipSteps "6,44,50,51,64" -TotalSteps 67

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\check_smoke_logs.ps1 -ExpectedLogs "smoke_p0a.log,smoke_p0b.log"
#>
param(
    [string]$LogDir = $env:TEMP,
    [string]$ExpectedLogs = '',
    [string]$SkipSteps = '',
    [int]$TotalSteps = 0,
    [string]$SmokeBat = '',
    [switch]$EmitExpected,
    [switch]$TierQuick
)

if ([string]::IsNullOrEmpty($SmokeBat)) {
    $SmokeBat = Join-Path (Split-Path $PSScriptRoot -Parent) 'run_smoke.bat'
}

$skip = @{}
foreach ($s in ($SkipSteps -split ',')) {
    $t = $s.Trim()
    if ($t -match '^\d+$') { $skip[[int]$t] = $true }
}

# QUICK tier runs exactly ALWAYS_STEPS: parse that one list from the script itself.
$always = @{}
if ($TierQuick -and (Test-Path -LiteralPath $SmokeBat)) {
    $batText = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($SmokeBat))
    $mAlways = [regex]::Match($batText, '(?m)^\s*set "ALWAYS_STEPS=([0-9,]+)"')
    if ($mAlways.Success) {
        foreach ($s in ($mAlways.Groups[1].Value -split ',')) {
            $t = $s.Trim()
            if ($t -match '^\d+$') { $always[[int]$t] = $true }
        }
    }
}

# step -> log name, parsed from the step table (single source of truth: no second list to drift).
$stepLog = @{}
$tableSteps = 0
if (Test-Path -LiteralPath $SmokeBat) {
    $text = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($SmokeBat))
    $cur = -1
    foreach ($line in ($text -split "`r?`n")) {
        $m = [regex]::Match($line, '^\s*echo \[(\d+)/(\d+)\] ')
        if ($m.Success) {
            $cur = [int]$m.Groups[1].Value
            if ([int]$m.Groups[2].Value -gt $tableSteps) { $tableSteps = [int]$m.Groups[2].Value }
            continue
        }
        if ($cur -ge 0 -and -not $stepLog.ContainsKey($cur)) {
            $r = [regex]::Match($line, '> "%TEMP%\\([A-Za-z0-9_.]+\.log)"')
            if ($r.Success) { $stepLog[$cur] = $r.Groups[1].Value }
        }
    }
}

$expected = @()
$seenLog = @{}
$stepOf = @{}

# -EmitExpected: run_smoke.bat asks for the whitelist as one comma separated line, then
# passes it back via -ExpectedLogs. One parser, one source of truth; no second list.
if ($EmitExpected) {
    if ($stepLog.Count -eq 0) { exit 1 }
    if ($TierQuick -and $always.Count -eq 0) { exit 1 }
    foreach ($k in ($stepLog.Keys | Sort-Object)) {
        if ($skip.ContainsKey($k)) { continue }
        if ($TierQuick -and -not $always.ContainsKey($k)) { continue }
        $n = $stepLog[$k]
        if (-not $seenLog.ContainsKey($n)) {
            $seenLog[$n] = $true
            $expected += $n
        }
    }
    [Console]::Out.Write(($expected -join ','))
    exit 0
}

# Always map log -> first step that writes it: ExpectedLogs override must still report the
# step number when a file is missing (A1 reverse test).
foreach ($k in ($stepLog.Keys | Sort-Object)) {
    $n = $stepLog[$k]
    if (-not $stepOf.ContainsKey($n)) { $stepOf[$n] = $k }
}
if (-not [string]::IsNullOrEmpty($ExpectedLogs)) {
    foreach ($n in ($ExpectedLogs -split ',')) {
        $t = $n.Trim()
        if ($t -ne '' -and -not $seenLog.ContainsKey($t)) {
            $seenLog[$t] = $true
            $expected += $t
        }
    }
} else {
    if ($stepLog.Count -eq 0) {
        Write-Host ("LOGCHECK: BAD (cannot derive expected logs; pass -ExpectedLogs or -SmokeBat)")
        exit 1
    }
    foreach ($k in ($stepLog.Keys | Sort-Object)) {
        if ($skip.ContainsKey($k)) { continue }
        $n = $stepLog[$k]
        # Two steps can share one log (e.g. 50 writes it, 51 asserts on it): count the file once.
        if (-not $seenLog.ContainsKey($n)) {
            $seenLog[$n] = $true
            $expected += $n
        }
    }
}

if ($expected.Count -eq 0) {
    Write-Host ("LOGCHECK: BAD (expected log set is empty)")
    exit 1
}

if ($TotalSteps -le 0) {
    if ($TierQuick -and $always.Count -gt 0) {
        $TotalSteps = $always.Count
    } else {
        $TotalSteps = $tableSteps
        if ($skip.Count -gt 0 -and $tableSteps -gt 0) { $TotalSteps = $tableSteps - $skip.Count }
    }
}

$bad = 0
$badFiles = 0
# Build the full-width colon from char codes: this script may be read with an ANSI codepage.
$reResultFail = '(?i)RESULT\s*[' + [char]0x3A + [char]0xFF1A + ']\s*FAIL'

foreach ($name in $expected) {
    $path = Join-Path $LogDir $name
    $stepTag = ''
    if ($stepOf.ContainsKey($name)) { $stepTag = ' (step ' + $stepOf[$name] + ')' }
    if (-not (Test-Path -LiteralPath $path)) {
        Write-Host ("BAD  " + $name + ": missing expected log" + $stepTag)
        $bad++
        $badFiles++
        continue
    }
    if ((Get-Item -LiteralPath $path).Length -le 0) {
        Write-Host ("BAD  " + $name + ": empty log" + $stepTag)
        $bad++
        $badFiles++
        continue
    }
    $fileHits = 0
    $lineNo = 0
    foreach ($line in [IO.File]::ReadAllLines($path, [Text.Encoding]::UTF8)) {
        $lineNo++
        $isBad = $false
        if ($line.Contains("SCRIPT ERROR")) {
            $isBad = $true
        } elseif ($line -match 'RESULT\s+FAIL') {
            $isBad = $true
        } elseif ($line -match 'FAILED\s+[1-9]') {
            $isBad = $true
        } elseif ($line -match '(?i)\b[1-9]\d*\s+fails?\b(?!\s*[:=]\s*0\b)') {
            $isBad = $true
        } elseif ($line -match '(?i)\bfails?\s*[:=]\s*[1-9]\d*\b') {
            $isBad = $true
        } elseif ($line -match $reResultFail) {
            $isBad = $true
        }
        if ($isBad) {
            $excerpt = $line.Trim()
            if ($excerpt.Length -gt 120) { $excerpt = $excerpt.Substring(0, 120) }
            Write-Host ("BAD  {0}:{1}  {2}" -f $name, $lineNo, $excerpt)
            $bad++
            $fileHits++
        }
    }
    if ($fileHits -gt 0) { $badFiles++ }
}

if ($bad -gt 0) {
    Write-Host ("LOGCHECK: BAD ({0} hits in {1}/{2} files)" -f $bad, $badFiles, $expected.Count)
    exit 1
}

$assertSteps = $TotalSteps - $expected.Count
if ($assertSteps -lt 0) { $assertSteps = 0 }
Write-Host ("LOGCHECK: OK ({0} suite logs + {1} assertion steps)" -f $expected.Count, $assertSteps)
exit 0
