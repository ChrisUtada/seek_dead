param(
    [Parameter(Mandatory = $true)]
    [string]$Steps,
    [string]$Godot = 'D:\Godot\Godot_v4.7-stable_win64.exe\Godot_v4.7-stable_win64_console.exe',
    [string]$Archive = ''
)
# run_segments.ps1 - run gate steps as independent processes, reusing the exact
# command lines from run_smoke.bat (single source of truth; no re-assembly).
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_segments.ps1 -Steps "4,19,76,108"
#   ... -Steps "4,19" -Archive docs/_evidence/w11b_f5_2026-12-08
#
# Each step: own Godot process, own APPDATA (%TEMP%\sd_seg_appdata_<step>),
# log %TEMP%\seg_<step>.log. Step 51 (assertion step) replays findstr on
# %TEMP%\seg_50.log, so run step 50 first.
#
# The script only reads run_smoke.bat; it never changes gate semantics.

$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
$bat = Join-Path $root 'run_smoke.bat'
if (-not (Test-Path $bat)) { throw "run_smoke.bat not found: $bat" }
$stepList = @($Steps.Split(',') | ForEach-Object { [int]$_.Trim() } | Where-Object { $_ -ge 1 -and $_ -le 108 })
if ($stepList.Count -eq 0) { throw "no valid steps given (use -Steps ""4,19,108"")" }

# --- Extract one command line per step: the first executable line after [N/108]. ---
$lines = Get-Content $bat -Encoding UTF8
$cmdMap = @{}
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match 'echo \[(\d+)/108\]') {
        $n = [int]$matches[1]
        for ($j = $i + 1; $j -lt [Math]::Min($i + 80, $lines.Count); $j++) {
            $t = $lines[$j].Trim()
            if ($t.StartsWith('"%GODOT%"') -or $t.StartsWith('findstr ')) {
                if (-not $cmdMap.ContainsKey($n)) { $cmdMap[$n] = $t }
                break
            }
        }
    }
}

# --- Godot writes UTF-8 to stdout; cmd redirection keeps those bytes. ---
$utf8 = New-Object Text.UTF8Encoding($false)
function Read-Log([string]$path) {
    if (-not (Test-Path $path)) { return '' }
    return $utf8.GetString([IO.File]::ReadAllBytes($path))
}

if ($Archive -ne '') {
    $Archive = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Archive)
    New-Item -ItemType Directory -Force $Archive | Out-Null
}

$fails = 0
foreach ($s in ($stepList | Sort-Object -Unique)) {
    if (-not $cmdMap.ContainsKey($s)) {
        Write-Output ("[{0}] SKIP: no command found in run_smoke.bat" -f $s)
        $fails++
        continue
    }
    $raw = [string]$cmdMap[$s]

    # Isolated APPDATA per step so no test can touch the real save.
    $appdata = Join-Path $env:TEMP ("sd_seg_appdata_" + $s)
    Remove-Item -Recurse -Force $appdata -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force $appdata | Out-Null
    $env:APPDATA = $appdata

    $log = Join-Path $env:TEMP ("seg_" + $s + ".log")
    $isReplay = $raw.StartsWith('findstr ')

    if ($isReplay) {
        # Step 51: same-tier assertion. Run the command verbatim, but read this
        # runner's step-50 log instead of the gate's smoke_ name.
        $cmd = $raw.Replace('smoke_patternsample.log', 'seg_50.log')
        & cmd /c $cmd
        $code = $LASTEXITCODE
        $resLine = if ($code -eq 0) { 'findstr PATTERNSIG|RESULT PASS -> found' } else { 'findstr -> NOT FOUND' }
        Write-Output ("[{0}] exit={1} :: {2}" -f $s, $code, $resLine)
        if ($Archive -ne '') {
            $txt = "step=$s replay`r`nexit=$code`r`ncommand: $cmd`r`nresult: $resLine`r`n"
            [IO.File]::WriteAllText((Join-Path $Archive ("seg_{0}.txt" -f $s)), $txt, (New-Object Text.UTF8Encoding($false)))
        }
        if ($code -ne 0) { $fails++ }
        continue
    }

    # Drop the gate's own redirection; we redirect to our seg_<step>.log.
    $cmd = $raw
    $cmd = [regex]::Replace($cmd, '\s*>\s*"%TEMP%\\[^"]+"\s*2>&1\s*$', '')
    $cmd = $cmd.Replace('"%GODOT%"', ('"' + $Godot + '"'))
    $cmd = $cmd.Replace('%TEMP%', $env:TEMP)
    if (-not (Test-Path $Godot)) { throw "Godot not found: $Godot" }

    $sw = [Diagnostics.Stopwatch]::StartNew()
    & cmd /c ("cd /d `"$root`" && " + $cmd + ' > "' + $log + '" 2>&1')
    $code = $LASTEXITCODE
    $sw.Stop()

    $text = Read-Log $log
    $resLine = '(no RESULT line)'
    foreach ($ln in ($text -split "`r?`n")) {
        if ($ln -match 'RESULT (PASS|FAIL)' -or $ln -match 'PASSED \d+ / FAILED') { $resLine = $ln.Trim() }
    }
    Write-Output ("[{0}] exit={1} {2}s :: {3}" -f $s, $code, [int]$sw.Elapsed.TotalSeconds, $resLine)

    if ($Archive -ne '') {
        $tail = ($text -split "`r?`n" | Select-Object -Last 30) -join "`r`n"
        $hdr = @(
            ("step={0}" -f $s),
            ("exit={0} elapsed={1}s at {2}" -f $code, [int]$sw.Elapsed.TotalSeconds, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')),
            ("result: " + $resLine),
            '--- tail ---'
        ) -join "`r`n"
        [IO.File]::WriteAllText((Join-Path $Archive ("seg_{0}.txt" -f $s)), ($hdr + "`r`n" + $tail + "`r`n"), (New-Object Text.UTF8Encoding($false)))
    }

    if ($code -ne 0) { $fails++ }
}

Write-Output ("segments done: {0} step(s), {1} non-zero exit(s)" -f $stepList.Count, $fails)
if ($fails -gt 0) { exit 1 }
