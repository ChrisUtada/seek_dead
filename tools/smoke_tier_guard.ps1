<#
.SYNOPSIS
    FAST/FULL tier guard for run_smoke.bat.

.DESCRIPTION
    -Record  After a green --full run: write %TEMP%\smoke_last_full.txt as
             "<short-head>|<ISO-8601 local time>".
    -Check   In FAST tier: if the working HEAD differs from the last recorded
             full run and the diff touches a protected path, print one warning
             line suggesting --full. Never fails the gate (always exits 0).

    Protected paths (gameplay rules / content that the full run exists to guard):
        scripts/battle/  resources/patterns/  resources/weapon_templates/  resources/symbols/

    Read-only for -Check. ASCII only on purpose: PowerShell 5.1 reads BOM-less
    scripts with the ANSI code page.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\smoke_tier_guard.ps1 -Record
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\smoke_tier_guard.ps1 -Check
#>
param(
    [switch]$Record,
    [switch]$Check,
    [string]$RecordPath = (Join-Path $env:TEMP 'smoke_last_full.txt'),
    [string]$RepoRoot = ''
)

if ([string]::IsNullOrEmpty($RepoRoot)) {
    $RepoRoot = Split-Path $PSScriptRoot -Parent
}

$Protected = @(
    'scripts/battle/',
    'resources/patterns/',
    'resources/weapon_templates/',
    'resources/symbols/'
)

function Get-HeadShort {
    $h = & git -C $RepoRoot rev-parse --short HEAD 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    $first = @($h | Where-Object { $_ -ne '' })[0]
    if ($null -eq $first) { return $null }
    return $first.Trim()
}

if ($Record) {
    $head = Get-HeadShort
    if ($head) {
        $stamp = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
        Set-Content -LiteralPath $RecordPath -Value ($head + '|' + $stamp) -Encoding ASCII
        Write-Host ('[smoke] recorded last --full: ' + $head + ' at ' + $stamp)
    } else {
        Write-Host '[smoke] could not record last --full (git HEAD unavailable)'
    }
    exit 0
}

if ($Check) {
    $head = Get-HeadShort
    if (-not $head) {
        Write-Host '[smoke] tier guard: git HEAD unavailable, skipped'
        exit 0
    }
    if (-not (Test-Path -LiteralPath $RecordPath)) {
        Write-Host '[smoke] NOTE: no --full record yet; run run_smoke.bat --full before touching protected paths'
        exit 0
    }
    $line = @(Get-Content -LiteralPath $RecordPath -TotalCount 1)[0]
    if ([string]::IsNullOrEmpty($line)) { exit 0 }
    $last = $line.Split('|')[0].Trim()
    if ([string]::IsNullOrEmpty($last)) { exit 0 }
    if ($last -eq $head) { exit 0 }

    $diff = & git -C $RepoRoot diff --name-only ($last + '..HEAD') -- $Protected 2>$null
    if ($LASTEXITCODE -ne 0) {
        Write-Host ('[smoke] WARNING: cannot compare protected paths ' + $last + '..' + $head + '; run run_smoke.bat --full if unsure')
        exit 0
    }
    $hits = @($diff | Where-Object { $_ -ne '' })
    if ($hits.Count -gt 0) {
        Write-Host ('[smoke] WARNING: protected paths changed since last --full (' + $last + '), ' + $hits.Count + ' file(s): run run_smoke.bat --full')
        $hits | Select-Object -First 12 | ForEach-Object { Write-Host ('  - ' + $_) }
    }
    exit 0
}

Write-Host 'usage: smoke_tier_guard.ps1 -Record | -Check'
exit 0
