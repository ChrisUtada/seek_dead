<#
.SYNOPSIS
    --since impact selection for run_smoke.bat.

.DESCRIPTION
    Reads tools/impact_map.txt (step=glob[,glob...]) and the step table in
    run_smoke.bat (echo [N/105] ... + res://tests/<name>), then decides which
    steps run for the diff since a git ref.

    Rules (W8 gate work order, W9 B/C):
      1. CORE_STEPS (passed by run_smoke.bat) always run.
      2. Steps NOT listed in impact_map.txt always run (conservative default).
      3. Listed steps run only when the diff matches one of their globs.
      4. Every skipped step is printed as SKIPSTEP|<step>|<name>|<reason>.
      5. A step always runs when its OWN suite file changed (tests/<name>.gd/.tscn),
         and the whole gate runs when the gate tooling itself changed.
      6. A final RUNCOUNT/SELECTED/SKIPLIST line feeds the bat.
      7. impact_map.txt may carry `@all=<glob>,...` lines (shared battle core):
         when the diff matches any of them, every step runs.
      8. The ONLY allowed skip reason is "no match" from the impact map. Any
         manual skip (env var, edited log, hand-picked step list) is a discipline
         violation; the printed SKIPSTEP lines are the audit trail.
      9. 0 skips means the selection is equivalent to --full; a NOTE line says so.

    Output is ASCII except the 0-skip NOTE line (no other localized text).
    Matching: ** = any path segment(s), * = within one segment, ? = one char.

.PARAMETER SinceRef
    Git ref to diff against the working tree (or against -UntilRef when given).
    cmd eats `^` as an escape character, so pass the parent commit hash or a
    revision expression such as `HEAD~1` (the script resolves it via rev-parse).

.PARAMETER UntilRef
    Optional second ref: diff SinceRef..UntilRef (used to replay a commit).

.PARAMETER CoreSteps
    Comma separated steps that must always run, e.g. "4,53,59".

.PARAMETER Paths
    Optional comma separated pathspecs passed to `git diff -- <paths>`. Used to
    replay a domain-only slice of a commit (e.g. resources/rooms,resources/archetypes)
    without its gate-wiring files forcing a full run.

.PARAMETER ImpactMap
    Path to impact_map.txt (default: tools/impact_map.txt next to this script).

.PARAMETER SmokeBat
    Path to run_smoke.bat (default: repo root run_smoke.bat).
#>
param(
    [Parameter(Mandatory=$true)][string]$SinceRef,
    [string]$UntilRef = '',
    [string]$Paths = '',
    [string]$CoreSteps = '',
    [string]$ImpactMap = '',
    [string]$SmokeBat = ''
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrEmpty($SmokeBat)) {
    $SmokeBat = Join-Path (Split-Path $PSScriptRoot -Parent) 'run_smoke.bat'
}
if ([string]::IsNullOrEmpty($ImpactMap)) {
    $ImpactMap = Join-Path $PSScriptRoot 'impact_map.txt'
}
if (-not (Test-Path -LiteralPath $SmokeBat)) {
    [Console]::Error.WriteLine("select_steps: missing $SmokeBat")
    exit 2
}
if (-not (Test-Path -LiteralPath $ImpactMap)) {
    [Console]::Error.WriteLine("select_steps: missing $ImpactMap")
    exit 2
}

# ---- resolve refs (supports HEAD~N; cmd eats `^` before we ever see it) ----
function Resolve-Ref([string]$ref) {
    if ([string]::IsNullOrEmpty($ref)) { return '' }
    $h = @(& git rev-parse --verify --quiet "$ref^{commit}" 2>$null)
    if ($LASTEXITCODE -ne 0 -or $h.Count -eq 0) {
        [Console]::Error.WriteLine("select_steps: cannot resolve ref '$ref'")
        exit 2
    }
    return $h[0].Trim()
}
$sinceHash = Resolve-Ref $SinceRef
$untilHash = Resolve-Ref $UntilRef

# ---- changed files -------------------------------------------------------
$diffArgs = @('diff', '--name-only', '--no-renames')
if ([string]::IsNullOrEmpty($UntilRef)) {
    $diffArgs += @($sinceHash)
} else {
    $diffArgs += @($sinceHash, $untilHash)
}
if (-not [string]::IsNullOrEmpty($Paths)) {
    $diffArgs += @('--')
    foreach ($p in ($Paths -split ',')) {
        $t = $p.Trim()
        if ($t -ne '') { $diffArgs += $t }
    }
}$changed = @(& git @diffArgs 2>$null)
if ($LASTEXITCODE -ne 0) {
    [Console]::Error.WriteLine("select_steps: git diff failed for $SinceRef")
    exit 2
}
$changed = @($changed | ForEach-Object { ($_ -replace '\\', '/').Trim() } | Where-Object { $_ -ne '' })
[Console]::Out.WriteLine(('RESOLVED|{0}|{1}' -f $sinceHash, $untilHash))
if (-not [string]::IsNullOrEmpty($Paths)) {
    [Console]::Out.WriteLine(('PATHS|{0}' -f $Paths))
}
if ($changed.Count -eq 0) {
    [Console]::Out.WriteLine('NODIFF|||')
    exit 0
}

# Gate tooling itself changed -> no step may be skipped (the selection rules moved).
$gateTouched = $false
foreach ($g in @('run_smoke.bat', 'tools/impact_map.txt', 'tools/select_steps.ps1', 'tools/check_smoke_logs.ps1')) {
    if ($changed -contains $g) { $gateTouched = $true }
}

# ---- step table from run_smoke.bat --------------------------------------
$text = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($SmokeBat))
$stepName = @{}
$maxStep = 0
$cur = -1
foreach ($line in ($text -split "`r?`n")) {
    $m = [regex]::Match($line, '^\s*echo \[(\d+)/(\d+)\] ')
    if ($m.Success) {
        $cur = [int]$m.Groups[1].Value
        if ([int]$m.Groups[2].Value -gt $maxStep) { $maxStep = [int]$m.Groups[2].Value }
        continue
    }
    if ($cur -ge 0 -and -not $stepName.ContainsKey($cur)) {
        $r = [regex]::Match($line, 'res://tests/([A-Za-z0-9_]+)\.(?:tscn|gd)')
        if ($r.Success) { $stepName[$cur] = $r.Groups[1].Value }
    }
}
if ($maxStep -le 0) {
    [Console]::Error.WriteLine('select_steps: cannot parse the step table from run_smoke.bat')
    exit 2
}

# ---- impact map ----------------------------------------------------------
$map = @{}
$allGlobs = @()
foreach ($line in (Get-Content -LiteralPath $ImpactMap -Encoding ASCII)) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    if ($t.StartsWith('@all=')) {
        $allGlobs += @($t.Substring(5) -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
        continue
    }
    $m = [regex]::Match($t, '^(\d+)\s*=\s*(.+)$')
    if (-not $m.Success) { continue }
    $globs = @($m.Groups[2].Value -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    if ($globs.Count -gt 0) { $map[[int]$m.Groups[1].Value] = $globs }
}

function ConvertTo-GlobRegex([string]$glob) {
    $e = [regex]::Escape($glob)
    $e = $e -replace '\\\*\\\*', '.*'
    $e = $e -replace '\\\*', '[^/]*'
    $e = $e -replace '\\\?', '[^/]'
    return '^' + $e + '$'
}

$core = @{}
foreach ($s in ($CoreSteps -split ',')) {
    $t = $s.Trim()
    if ($t -match '^\d+$') { $core[[int]$t] = $true }
}

# Shared battle core (@all) changed -> every step runs, like gate tooling.
$sharedTouched = $false
foreach ($g in $allGlobs) {
    $re = ConvertTo-GlobRegex $g
    foreach ($f in $changed) {
        if ($f -match $re) { $sharedTouched = $true; break }
    }
    if ($sharedTouched) { break }
}

$selected = @()
$skipped = @()
$matched = @()
$skipReason = @{}

for ($step = 1; $step -le $maxStep; $step++) {
    $name = $stepName[$step]
    if ([string]::IsNullOrEmpty($name)) { $name = "step$step" }
    $run = $false
    $reason = ''
    if ($gateTouched) {
        $run = $true
        $reason = 'gate tooling changed'
    } elseif ($sharedTouched) {
        $run = $true
        $reason = 'shared battle core changed (@all)'
    } elseif ($core.ContainsKey($step)) {
        $run = $true
        $reason = 'CORE'
    } elseif (($changed -contains "tests/$name.gd") -or ($changed -contains "tests/$name.tscn")) {
        $run = $true
        $reason = 'own suite changed'
    } elseif (-not $map.ContainsKey($step)) {
        $run = $true
        $reason = 'unregistered (conservative run)'
    } else {
        $globs = $map[$step]
        $hit = $null
        foreach ($g in $globs) {
            $re = ConvertTo-GlobRegex $g
            foreach ($f in $changed) {
                if ($f -match $re) { $hit = $g; break }
            }
            if ($null -ne $hit) { break }
        }
        if ($null -ne $hit) {
            $run = $true
            $reason = "matched $hit"
        } elseif ($globs -contains 'skip-always') {
            $run = $false
            $reason = 'not applicable (map marker)'
        } else {
            $run = $false
            $reason = 'no match: ' + ($globs -join ',')
        }
    }
    if ($run) {
        $selected += $step
        if ($reason.StartsWith('matched ')) {
            $matched += $step
            [Console]::Out.WriteLine(('MATCHSTEP|{0}|{1}|{2}' -f $step, $name, $reason))
        }
    } else {
        $skipped += $step
        $skipReason[$step] = $reason
        [Console]::Out.WriteLine(('SKIPSTEP|{0}|{1}|{2}' -f $step, $name, $reason))
    }
}

[Console]::Out.WriteLine(('MATCHED|{0}' -f (($matched | Sort-Object) -join ',')))
[Console]::Out.WriteLine(('SELECTED|{0}' -f (($selected | Sort-Object) -join ',')))
[Console]::Out.WriteLine(('SKIPLIST|{0}' -f (($skipped | Sort-Object) -join ',')))
[Console]::Out.WriteLine(('RUNCOUNT|{0}' -f $selected.Count))
[Console]::Out.WriteLine(('SUMMARY|run {0} / skip {1}' -f $selected.Count, $skipped.Count))
if ($skipped.Count -eq 0) {
    # 0 skip = execution-equivalent to --full (W0 section 6): run only --full.
    # Build the localized NOTE from code points so this file stays ASCII (PS 5.1 reads
    # BOM-less scripts as ANSI; a UTF-8 literal would be mangled).
    $note = 'NOTE: ' + [char]0x9009 + [char]0x62E9 + [char]0x7ED3 + [char]0x679C + '=' +
        [char]0x5168 + [char]0x91CF + [char]0xFF0C + [char]0x5EFA + [char]0x8BAE +
        [char]0x76F4 + [char]0x63A5 + [char]0x8DD1 + ' --full'
    [Console]::Out.WriteLine($note)
}
exit 0
