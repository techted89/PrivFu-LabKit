<# 
.SYNOPSIS
    Verify PrivFu-LabKit tree, binaries, scripts, and cookbook resources.

.DESCRIPTION
    Checks required directories/files, non-zero sizes, PowerShell syntax,
    PE executables, checksum pairs, and cookbook imports. Writes a Markdown
    report to automation/logs/verification-<timestamp>.md and prints a summary.

.PARAMETER OutDir
    Report directory. Defaults to automation/logs.

.EXAMPLE
    .\Verify-LabKit.ps1
#>
[CmdletBinding()]
param(
    [string]$OutDir = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $Root 'automation/logs' }
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path
$Report = Join-Path $OutDir ('verification-{0}.md' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

$issues = New-Object System.Collections.ArrayList
$ok = New-Object System.Collections.ArrayList

function Add-Ok([string]$Message) { [void]$ok.Add($Message) }
function Add-Issue([string]$Severity, [string]$Message) { [void]$issues.Add([pscustomobject]@{ Severity = $Severity; Message = $Message }) }

function Test-File([string]$Path, [int64]$MinBytes = 1) {
    if (-not (Test-Path -LiteralPath $Path)) { Add-Issue 'High' "Missing: $Path"; return $false }
    $len = (Get-Item -LiteralPath $Path).Length
    if ($len -lt $MinBytes) { Add-Issue 'High' "Too small ($len bytes): $Path"; return $false }
    Add-Ok "File OK: $Path ($len bytes)"
    return $true
}

function Test-Ps1([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { Add-Issue 'High' "Missing script: $Path"; return }
    $errs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errs)
    if ($errs -and $errs.Count -gt 0) { Add-Issue 'High' "Syntax error in $Path : $($errs[0].Message)" }
    else { Add-Ok "PS syntax OK: $Path" }
}

# Required layout
$required = @(
    'README.md','docs/ARCHITECTURE.md','docs/LINK-AUDIT.md','docs/OPERATIONS.md',
    'bin/windows-x64/privfuctl.exe','bin/windows-arm64/privfuctl-arm64.exe','bin/linux/privfuctl-linux',
    'bin/windows-x64/PrivFu-Automation.ps1','bin/windows-x64/Cookbook-Automation.ps1',
    'tui/LabKit-TUI.ps1','System/LabKit-Scan.ps1',
    'automation/tools.json','automation/jobs.example.json'
)
foreach ($r in $required) { Test-File (Join-Path $Root $r) | Out-Null }

# PoC sections
$pocDir = Join-Path $Root 'bin/windows-x64/PoCs'
$sections = @('ArtsOfGetSystem','KernelWritePoCs','PowerOfTcb','PrivilegedOperations','TokenDump','PrivMan','S4uDelegator','SwitchPriv','TokenAssignor','TrustExec','UserRightsUtil')
foreach ($s in $sections) {
    $d = Join-Path $pocDir $s
    if (-not (Test-Path -LiteralPath $d)) { Add-Issue 'Medium' "Missing PoC section: $s"; continue }
    $count = @(Get-ChildItem -LiteralPath $d -Filter *.exe -ErrorAction SilentlyContinue).Count
    if ($count -eq 0) { Add-Issue 'Medium' "No executables in PoC section: $s" }
    else { Add-Ok "PoC section $s : $count exe(s)" }
}
$co = Join-Path $Root 'bin/windows-x64/CompileOnly'
foreach ($f in @('NamedPipeImpersonation.exe','SystemTaskExec.exe','TaskSchedulerStub.dll')) {
    Test-File (Join-Path $co $f) | Out-Null
}
foreach ($f in @('DesktopShellLib.dll','HijackShellLib.dll','PrivEditor.dll')) {
    Test-File (Join-Path $Root 'bin/windows-x64/Libraries' $f) | Out-Null
}

# Scripts
foreach ($p in @(
    (Join-Path $Root 'bin/windows-x64/PrivFu-Automation.ps1'),
    (Join-Path $Root 'bin/windows-x64/Cookbook-Automation.ps1'),
    (Join-Path $Root 'bin/windows-x64/Invoke-LabOrchestrator.ps1'),
    (Join-Path $Root 'bin/tools/core/LabKit.Common.ps1'),
    (Join-Path $Root 'tui/LabKit-TUI.ps1'),
    (Join-Path $Root 'System/LabKit-Scan.ps1'),
    (Join-Path $Root 'bin/tools/fixed/TurnOffAV.ps1'),
    (Join-Path $Root 'bin/tools/fixed/UnquotedServicePath.ps1'),
    (Join-Path $Root 'bin/tools/fixed/StoredCredentialsRunas.ps1'),
    (Join-Path $Root 'bin/tools/fixed/StoredCredentialsWinlogon.ps1'),
    (Join-Path $Root 'bin/tools/fixed/EnableLocalAdmin.ps1'),
    (Join-Path $Root 'bin/tools/extra/PrivescEnum.ps1'),
    (Join-Path $Root 'bin/tools/build/Build-Cookbook.ps1')
)) { Test-Ps1 $p }

# Cookbook
foreach ($p in @(
    (Join-Path $Root 'cookbook/cookbook-playbooks.json'),
    (Join-Path $Root 'cookbook/cookbook-resources.json'),
    (Join-Path $Root 'cookbook/cookbook-runbook.ps1')
)) { Test-File $p | Out-Null }
Test-Ps1 (Join-Path $Root 'cookbook/cookbook-runbook.ps1')

# Checksums
$checksum = Join-Path $Root 'cookbook/Binaries/Checksum-Binaries.txt'
if (Test-Path -LiteralPath $checksum) {
    foreach ($line in Get-Content -LiteralPath $checksum) {
        $line = $line.Trim()
        if (-not $line -or $line -match '^#') { continue }
        $m = [regex]::Match($line, '^(?<file>.+?)\s+(?<md5>[0-9a-fA-F]{32})$')
        if (-not $m.Success) { continue }
        $p = Join-Path (Split-Path -Parent $checksum) $m.Groups['file'].Value.Trim()
        if (-not (Test-Path -LiteralPath $p)) { Add-Issue 'High' "Checksum binary missing: $($m.Groups['file'].Value)"; continue }
        $actual = (Get-FileHash -LiteralPath $p -Algorithm MD5).Hash.ToLowerInvariant()
        if ($actual -ne $m.Groups['md5'].Value.ToLowerInvariant()) { Add-Issue 'High' "Checksum mismatch: $($m.Groups['file'].Value)" }
        else { Add-Ok "Checksum OK: $($m.Groups['file'].Value)" }
    }
}

# Known missing/optional items
if (-not (Test-Path -LiteralPath (Join-Path $Root 'bin/windows-x64/PrivManDrv.sys'))) {
    Add-Ok 'PrivManDrv.sys not built (Windows/WDK required) — documented exception.'
}

# Report
$lines = New-Object System.Collections.ArrayList
[void]$lines.Add('# PrivFu-LabKit Verification')
[void]$lines.Add('')
[void]$lines.Add("- Generated: $(Get-Date -Format 'o')")
[void]$lines.Add("- Root: $Root")
[void]$lines.Add("- OK items: $($ok.Count)")
[void]$lines.Add("- Issues: $($issues.Count)")
[void]$lines.Add('')
[void]$lines.Add('## Issues')
[void]$lines.Add('')
if ($issues.Count -eq 0) { [void]$lines.Add('None.') }
else {
    [void]$lines.Add('| Severity | Message |')
    [void]$lines.Add('|---|---|')
    foreach ($i in $issues) { [void]$lines.Add("| $($i.Severity) | $($i.Message) |") }
}
[void]$lines.Add('')
[void]$lines.Add('## OK items')
[void]$lines.Add('')
foreach ($o in $ok) { [void]$lines.Add("- $o") }
Set-Content -LiteralPath $Report -Value ($lines -join "`n") -Encoding UTF8

Write-Host ''
Write-Host "LabKit verification: $($ok.Count) OK, $($issues.Count) issue(s)" -ForegroundColor Cyan
Write-Host "Report: $Report" -ForegroundColor DarkGray
if ($issues.Count -gt 0) {
    $issues | ForEach-Object { Write-Host " [$($_.Severity)] $($_.Message)" -ForegroundColor Yellow }
    exit 1
}
exit 0