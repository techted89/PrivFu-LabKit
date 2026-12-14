<#
.SYNOPSIS
    Non-destructive prerequisite checker for PrivFu-LabKit Windows build/runtime environment.

.DESCRIPTION
    Reads automation/dependency-manifest.json and runs read-only detection for every component.
    Works on Windows and non-Windows; non-Windows hosts report platform-specific items as
    NotApplicable/Unknown without failing the overall check (unless -RequireWindows is used).
    Default mode is read-only (no downloads, no system changes, no elevation required).

.PARAMETER ManifestPath
    Path to the dependency manifest JSON. Defaults to <repo>/automation/dependency-manifest.json.

.PARAMETER ComponentIds
    Comma-separated list of component IDs to check. Defaults to all components.

.PARAMETER IncludeOptional
    Include optional (required=false) components in the output and exit-code evaluation.
    Default: optional components are reported but do not affect the exit code unless this is set.

.PARAMETER RequireWindows
    On non-Windows hosts, treat Windows-only components as failures instead of NotApplicable.
    Default: NotApplicable/Unknown on non-Windows do not cause non-zero exit.

.PARAMETER Json
    Emit machine-readable JSON instead of a table.

.PARAMETER Out
    Optional output path for the JSON/markdown report. With -Json, writes raw JSON.
    Without -Json, writes a markdown summary.

.PARAMETER RepoRoot
    Repository root. Defaults to three levels up from this script.

.PARAMETER FailOnMissing
    Exit with code 1 if any required component is Missing or Outdated (default).
    Combine with -IncludeOptional to also fail on OptionalMissing.

.PARAMETER Strict
    Treat Unknown status (e.g., non-Windows reference-assemblies not cached) as failures.
    Default: Unknown is a warning only.

.EXAMPLE
    .\Test-LabPrerequisites.ps1
    # Full read-only check; table output; exit 1 if any required is Missing/Outdated.

.EXAMPLE
    .\Test-LabPrerequisites.ps1 -Json -Out .\automation\prereqs\check-result.json
    # JSON output for CI consumption.

.EXAMPLE
    .\Test-LabPrerequisites.ps1 -ComponentIds dotnet-framework-4.7.2-runtime,dotnet-sdk-8.0
    # Check only the runtime and SDK.

.NOTES
    PowerShell 5.1+ and PowerShell 7+ compatible. Dot-sources bin/tools/prereqs/LabPrerequisite.ps1.
    Run from the repo root or any subdirectory; the script locates the repo automatically.
#>

[CmdletBinding()]
param(
    [string]$ManifestPath = '',
    [string[]]$ComponentIds = @(),
    [switch]$IncludeOptional,
    [switch]$RequireWindows,
    [switch]$Json,
    [string]$Out = '',
    [string]$RepoRoot = '',
    [switch]$FailOnMissing,
    [switch]$Strict
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$library = Join-Path $scriptDir '..\prereqs\LabPrerequisite.ps1'
if (-not (Test-Path -LiteralPath $library)) {
    Write-Error "Library not found: $library"
    exit 1
}
. $library

# Resolve paths
if (-not $RepoRoot) { $RepoRoot = Get-LabRepoRoot }
if (-not $ManifestPath) { $ManifestPath = Get-LabDefaultManifestPath -RepoRoot $RepoRoot }

Write-Host "Loading manifest: $ManifestPath" -ForegroundColor Cyan
$manifest = Get-LabPrerequisiteManifest -Path $ManifestPath

# Filter components
$components = @($manifest.components)
if ($ComponentIds -and $ComponentIds.Count -gt 0) {
    $wanted = @($ComponentIds | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $components = @($components | Where-Object { $wanted -contains $_.id })
    if ($components.Count -ne $wanted.Count) {
        $missing = @($wanted | Where-Object { $components.id -notcontains $_ })
        Write-Warning "Component ID(s) not found in manifest: $($missing -join ', ')"
    }
}
if (-not $IncludeOptional) {
    $components = @($components | Where-Object { $_.required })
}

# Pre-compute shared context
$osInfo = Get-LabWindowsInfo
$elevation = Test-LabElevation
Write-Host "OS: $($osInfo.Label); Windows: $($osInfo.IsWindows); Elevated: $($elevation.IsElevated)" -ForegroundColor DarkGray

# Run checks
$results = New-Object System.Collections.Generic.List[object]
foreach ($component in $components) {
    $result = Get-LabComponentStatus -Component $component -RepoRoot $RepoRoot -OsInfo $osInfo -Elevation $elevation
    $results.Add($result)
}

# Summarize
$summary = Get-LabPrerequisiteSummary -Results $results

# Output
if ($Json -or $Out) {
    $report = Write-LabPrerequisiteReport -Results $results -Out $Out -Json:$Json
    if ($Json -and -not $Out) { Write-Output $report }
    elseif ($Out) { Write-Host "Report: $Out" }
}
else {
    $null = Write-LabPrerequisiteReport -Results $results
    Write-Host ""
}

# Exit code logic
$exitCode = 0
$blockingStatuses = @('Missing', 'Outdated')
if ($Strict) { $blockingStatuses += 'Unknown' }
$failedRequired = @($results | Where-Object { $_.Required -and $blockingStatuses -contains $_.Status })
if ($failedRequired.Count -gt 0) { $exitCode = 1 }
if ($IncludeOptional) {
    $failedOptional = @($results | Where-Object { -not $_.Required -and $_.Status -eq 'OptionalMissing' })
    if ($failedOptional.Count -gt 0) { $exitCode = 1 }
}
if (-not (Test-LabIsWindows) -and $RequireWindows) {
    $windowsOnly = @($results | Where-Object { $_.Status -eq 'NotApplicable' })
    if ($windowsOnly.Count -gt 0) { $exitCode = 2 }
}

exit $exitCode