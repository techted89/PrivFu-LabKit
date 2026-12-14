<#
.SYNOPSIS
    Build Cookbook source projects.

.DESCRIPTION
    Uses `dotnet build` to compile all csproj files in this directory.
    Requires .NET SDK with .NET Framework 4.7.2 targeting pack.
    On Linux, reference assemblies package is needed (already installed in build env).

.PARAMETER Configuration
    Build configuration: Debug|Release. Default Release.

.PARAMETER Clean
    Run `dotnet clean` first.

.EXAMPLE
    .\Build-Cookbook.ps1 -Configuration Release

.EXAMPLE
    .\Build-Cookbook.ps1 -Configuration Release -Clean
#>
[CmdletBinding()]
param(
    [ValidateSet('Debug','Release')]
    [string]$Configuration = 'Release',
    [string]$Root = '',
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
if (-not $Root) {
    if (Test-Path -LiteralPath (Join-Path $scriptDir 'Cookbook.sln')) { $Root = $scriptDir }
    else { $Root = Join-Path (Split-Path -Parent $scriptDir) 'cookbook/Build' }
}
$sln = Join-Path $Root 'Cookbook.sln'

if (-not (Test-Path -LiteralPath $sln)) {
    Write-Error "Solution not found: $sln"
    exit 1
}

if ($Clean) {
    Write-Host "[+] dotnet clean $sln -c $Configuration"
    dotnet clean $sln -c $Configuration
}

Write-Host "[+] dotnet build $sln -c $Configuration --no-restore"
$exit = dotnet build $sln -c $Configuration --no-restore

if ($LASTEXITCODE -ne 0) {
    Write-Error "Build failed with exit code $LASTEXITCODE"
    exit $LASTEXITCODE
}

Write-Host "[+] Build succeeded."
# List outputs
$bin = Join-Path $Root 'bin'
if (Test-Path -LiteralPath $bin) {
    Get-ChildItem -LiteralPath $bin -Recurse -Filter '*.exe' -ErrorAction SilentlyContinue |
        ForEach-Object { Write-Host "  $($_.FullName)" }
}