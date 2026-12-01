<#
.SYNOPSIS
    Parse %TEMP%\smoke_timing.log written by run_smoke.bat and report per-step cost.

.DESCRIPTION
    run_smoke.bat writes two lines per step:
        START|<step>|HH:mm:ss.fff
        END|<step>|HH:mm:ss.fff
    This script pairs them, joins the step label from run_smoke.bat, prints a table
    sorted by duration (slowest first) and flags steps over -SlowSeconds.

    Read-only: it never edits the bat or the logs. ASCII only on purpose - PowerShell
    5.1 reads BOM-less scripts with the ANSI code page, and non-ASCII text can swallow
    the closing brace of a block.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\smoke_timing.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\smoke_timing.ps1 -SlowSeconds 30
#>
param(
    [string]$LogPath = (Join-Path $env:TEMP 'smoke_timing.log'),
    [string]$SmokeBat = '',
    [double]$SlowSeconds = 45
)

if ([string]::IsNullOrEmpty($SmokeBat)) {
    $SmokeBat = Join-Path (Split-Path $PSScriptRoot -Parent) 'run_smoke.bat'
}

if (-not (Test-Path -LiteralPath $LogPath)) {
    Write-Host ("TIMING: no log at " + $LogPath)
    exit 1
}

# Step labels: "echo [12/70] something ..."
$labels = @{}
if (Test-Path -LiteralPath $SmokeBat) {
    $text = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($SmokeBat))
    foreach ($m in [regex]::Matches($text, 'echo \[(\d+)/\d+\] ([^\r\n]+)')) {
        $labels[[int]$m.Groups[1].Value] = $m.Groups[2].Value.Trim()
    }
}

$start = @{}
$end = @{}
foreach ($line in [IO.File]::ReadAllLines($LogPath)) {
    $parts = $line.Split('|')
    if ($parts.Count -lt 3) { continue }
    $kind = $parts[0].Trim()
    $n = 0
    if (-not [int]::TryParse($parts[1].Trim(), [ref]$n)) { continue }
    $t = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($parts[2].Trim(), 'HH:mm:ss.fff', $null, 0, [ref]$t)) { continue }
    if ($kind -eq 'START') { $start[$n] = $t }
    elseif ($kind -eq 'END') { $end[$n] = $t }
}

$rows = @()
foreach ($n in $start.Keys) {
    if (-not $end.ContainsKey($n)) { continue }
    $sec = ($end[$n] - $start[$n]).TotalSeconds
    if ($sec -lt 0) { $sec = $sec + 86400 }   # crossed midnight
    $label = ''
    if ($labels.ContainsKey($n)) { $label = $labels[$n] }
    $rows += [pscustomobject]@{ Step = $n; Seconds = [math]::Round($sec, 2); Label = $label }
}

if ($rows.Count -eq 0) {
    Write-Host ("TIMING: no complete step pair in " + $LogPath)
    exit 1
}

$sorted = $rows | Sort-Object -Property Seconds -Descending
$total = 0.0
foreach ($r in $rows) { $total += $r.Seconds }

Write-Host ''
Write-Host ('{0,4} {1,8}  {2}' -f 'STEP', 'SECONDS', 'LABEL')
Write-Host ('{0,4} {1,8}  {2}' -f '----', '-------', '-----')
foreach ($r in $sorted) {
    $flag = ''
    if ($r.Seconds -gt $SlowSeconds) { $flag = '  <== slow' }
    Write-Host ('{0,4} {1,8:F2}  {2}{3}' -f $r.Step, $r.Seconds, $r.Label, $flag)
}

$slow = @($rows | Where-Object { $_.Seconds -gt $SlowSeconds } | Sort-Object Step)
$slowIds = ($slow | ForEach-Object { $_.Step }) -join ','
Write-Host ''
Write-Host ('TIMING|steps={0}|total={1:F1}s|slow_threshold={2}s|slow={3}' -f $rows.Count, $total, $SlowSeconds, $slowIds)
