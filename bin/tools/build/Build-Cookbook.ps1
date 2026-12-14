<#
.SYNOPSIS
    Build Cookbook source projects.

.DESCRIPTION
    Uses `dotnet build` to compile all csproj files in cookbook/Build.
    Requires .NET SDK with .NET Framework 4.7.2 targeting pack.
    On Linux, reference assemblies package is needed (Microsoft.NETFramework.ReferenceAssemblies 1.0.3).
    By default on non-Windows hosts, only static validation is performed (PowerShell syntax, JSON schema, csproj path checks).
    Use -AllowLinuxCrossCompile to actually compile net472 IL on Linux (cross-compile, not a Windows runtime test).
    On Windows, full compilation and staging occurs.

.PARAMETER Configuration
    Build configuration: Debug|Release. Default Release.

.PARAMETER Clean
    Run `dotnet clean` first.

.PARAMETER AllowLinuxCrossCompile
    On non-Windows hosts, actually invoke `dotnet build` for net472 projects (produces IL only).
    Without this switch, the script performs static checks only and exits 0.

.PARAMETER Root
    Optional override for the cookbook/Build directory.

.EXAMPLE
    .\Build-Cookbook.ps1 -Configuration Release
    # On Windows: builds and stages. On Linux: static checks only.

.EXAMPLE
    .\Build-Cookbook.ps1 -Configuration Release -AllowLinuxCrossCompile
    # On Linux: cross-compiles net472 IL and stages to out/Release.

.EXAMPLE
    .\Build-Cookbook.ps1 -Configuration Release -Clean
#>

[CmdletBinding()]
param(
    [ValidateSet('Debug','Release')]
    [string]$Configuration = 'Release',
    [string]$Root = '',
    [switch]$Clean,
    [switch]$AllowLinuxCrossCompile
)

$ErrorActionPreference = 'Stop'
$isWindowsHost = ($PSVersionTable.PSEdition -eq 'Desktop')

# The sandbox/CI environment commonly exports `version=N/A`. MSBuild imports
# environment variables as properties, so $(Version) becomes an invalid package
# version and restore fails with "'N/A' is not a valid version string". Override
# it only for this process when it is exactly N/A; restore it when the script exits.
$originalVersion = $env:version
$envVersionOverridden = $false
if (-not $isWindowsHost -and $originalVersion -eq 'N/A') {
    $env:version = '1.0.0'
    $envVersionOverridden = $true
    Write-Host "[*] Overriding environment variable version=N/A with 1.0.0 for dotnet/MSBuild." -ForegroundColor DarkGray
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
if (-not $Root) {
    if (Test-Path -LiteralPath (Join-Path $scriptDir 'Cookbook.sln')) {
        $Root = $scriptDir
    }
    else {
        $labRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $scriptDir))
        $Root = Join-Path $labRoot 'cookbook/Build'
    }
}
if (-not (Test-Path -LiteralPath $Root)) {
    Write-Error "Build root not found: $Root"
    exit 1
}

$projects = @(Get-ChildItem -LiteralPath $Root -Filter *.csproj -File -ErrorAction SilentlyContinue | Sort-Object Name)
if ($projects.Count -eq 0) {
    Write-Error "No .csproj files found in $Root"
    exit 1
}

if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    Write-Error "dotnet SDK not found on PATH. Install .NET SDK 8.0+ and re-run."
    exit 2
}

if (-not $isWindowsHost) {
    if ($AllowLinuxCrossCompile) {
        Write-Host "[*] Non-Windows host with -AllowLinuxCrossCompile: cross-compiling net472 IL (not a Windows runtime test)." -ForegroundColor Yellow
    } else {
        Write-Host "[*] Non-Windows host: performing static validation only (use -AllowLinuxCrossCompile to cross-compile)." -ForegroundColor Yellow
        # Run static checks
        $staticLog = Join-Path $Root "out/StaticCheck-$(Get-Date -Format 'yyyyMMdd-HHmmss').md"
        $staticDir = Split-Path -Parent $staticLog
        if (-not (Test-Path -LiteralPath $staticDir)) { New-Item -ItemType Directory -Path $staticDir -Force | Out-Null }
        $staticResults = @()
        $staticResults += "## Static Validation Report"
        $staticResults += "Generated: $(Get-Date -Format u)"
        $staticResults += "Host: $env:COMPUTERNAME"
        $staticResults += "Configuration: $Configuration"
        $staticResults += ""

        # 1. PowerShell syntax check
        $staticResults += "### PowerShell Syntax Check"
        $psFiles = Get-ChildItem -LiteralPath (Split-Path -Parent (Split-Path -Parent $Root)) -Recurse -Filter *.ps1 -File -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch '[\\/]automation[\\/]logs[\\/]' -and $_.FullName -notmatch '[\\/]automation[\\/]scans[\\/]' -and $_.FullName -notmatch '[\\/]automation[\\/]runbooks[\\/]' -and $_.FullName -notmatch '[\\/]obj[\\/]' -and $_.FullName -notmatch '[\\/]bin[\\/]' -and $_.FullName -notmatch '[\\/]out[\\/]' }
        $psErrors = 0
        foreach ($f in $psFiles) {
            $errs = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
            if ($errs -and $errs.Count -gt 0) {
                $psErrors++
                $staticResults += "**FAIL** $($f.FullName): $($errs[0].Message)"
            }
        }
        if ($psErrors -eq 0) { $staticResults += "OK: $($psFiles.Count) PowerShell files parsed without errors." }
        else { $staticResults += "ERRORS: $psErrors file(s) have syntax errors." }

        # 2. JSON manifest validation
        $staticResults += ""
        $staticResults += "### JSON Manifest Validation"
        $jsonFiles = @(
            (Join-Path (Split-Path -Parent (Split-Path -Parent $Root)) 'automation/component-registry.json'),
            (Join-Path (Split-Path -Parent (Split-Path -Parent $Root)) 'automation/dependency-manifest.json'),
            (Join-Path (Split-Path -Parent (Split-Path -Parent $Root)) 'automation/tools.json'),
            (Join-Path $Root '..' 'cookbook-playbooks.json'),
            (Join-Path $Root '..' 'cookbook-resources.json')
        ) | Where-Object { Test-Path -LiteralPath $_ }
        $jsonErrors = 0
        foreach ($jf in $jsonFiles) {
            try { $null = Get-Content -LiteralPath $jf -Raw | ConvertFrom-Json -ErrorAction Stop }
            catch { $err = $_; $jsonErrors++; $staticResults += "**FAIL** ${jf}: $($err.Exception.Message)" }
        }
        if ($jsonErrors -eq 0) { $staticResults += "OK: $($jsonFiles.Count) JSON manifests valid." }
        else { $staticResults += "ERRORS: $jsonErrors JSON file(s) invalid." }

        # 3. csproj path checks
        $staticResults += ""
        $staticResults += "### csproj Compile Include Path Checks"
        $pathErrors = 0
        foreach ($proj in $projects) {
            $content = Get-Content -LiteralPath $proj.FullName -Raw
            # Find all Include="..." attributes (handles both single and double quotes)
            $includes = [regex]::Matches($content, 'Include\s*=\s*"([^"]*)"') | ForEach-Object { $_.Groups[1].Value }
            foreach ($include in $includes) {
                if ($include -match '^\.\./') {
                    $full = (Resolve-Path -LiteralPath (Join-Path $proj.DirectoryName $include) -ErrorAction SilentlyContinue)
                    if (-not $full) {
                        $pathErrors++
                        $staticResults += "**FAIL** ${proj.Name}: missing source $include"
                    }
                }
            }
        }
        if ($pathErrors -eq 0) { $staticResults += "OK: all referenced source files exist." }
        else { $staticResults += "ERRORS: $pathErrors missing source file(s)." }

        # Write static log
        $staticResults | Set-Content -LiteralPath $staticLog -Encoding UTF8
        Write-Host "Static validation log: $staticLog"
        if ($psErrors -gt 0 -or $jsonErrors -gt 0 -or $pathErrors -gt 0) {
            Write-Error "Static validation failed with errors."
            exit 1
        }
        Write-Host "[+] Static validation passed. net472 compilation deferred to Windows host." -ForegroundColor Green
        if ($envVersionOverridden) { $env:version = $originalVersion }
        exit 0
    }
}

$outRoot = Join-Path $Root "out/$Configuration"
if (-not (Test-Path -LiteralPath $outRoot)) {
    New-Item -ItemType Directory -Path $outRoot -Force | Out-Null
}

$results = New-Object System.Collections.Generic.List[object]
foreach ($proj in $projects) {
    Write-Host "[+] Building $($proj.Name) ($Configuration)" -ForegroundColor Cyan
    if ($Clean) {
        & dotnet clean $proj.FullName -c $Configuration --nologo 2>&1 | Out-Null
    }

    $staged = @()
    $output = & dotnet build $proj.FullName -c $Configuration --nologo 2>&1
    $code = $LASTEXITCODE
    $stageBin = Join-Path $proj.DirectoryName "bin/$Configuration/net472"
    if ($code -eq 0 -and (Test-Path -LiteralPath $stageBin)) {
        $staged = @(Get-ChildItem -LiteralPath $stageBin -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Length -gt 0 -and $_.Extension -in '.exe', '.dll', '.json', '.config', '.pdb' })
        if ($staged.Count -eq 0) {
            $code = 1
            $output = @("$output", "Build reported success but no non-zero .exe/.dll/.json/.config/.pdb output was found in $stageBin")
        }
        else {
            foreach ($file in $staged) {
                Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $outRoot $file.Name) -Force
            }
        }
    }

    $results.Add([pscustomobject]@{
        Project = $proj.Name
        Status = if ($code -eq 0) { 'Built' } else { 'Failed' }
        ExitCode = $code
        Staged = $staged.Count
        Output = ($output -join "`n")
    })

    if ($code -ne 0) {
        Write-Host "[!] $($proj.Name) failed:" -ForegroundColor Red
        $output | ForEach-Object { Write-Host "    $_" }
    }
}

$results | Format-Table Project,Status,ExitCode,Staged -AutoSize
$failed = @($results | Where-Object { $_.Status -eq 'Failed' })
if ($failed.Count -gt 0) {
    Write-Error "Build failed for $($failed.Count) project(s): $($failed.Project -join ', ')"
    exit 1
}

$stagedTotal = ($results | Measure-Object Staged -Sum).Sum
Write-Host "[+] Build succeeded: $($results.Count) project(s), $stagedTotal staged file(s)." -ForegroundColor Green
Write-Host "    Outputs: $outRoot"
Get-ChildItem -LiteralPath $outRoot -File | ForEach-Object { Write-Host "  $($_.Name)" }

# On Windows, record build environment details
if ($isWindowsHost) {
    $buildLog = Join-Path $outRoot "build-environment-$(Get-Date -Format 'yyyyMMdd-HHmmss').md"
    $envInfo = @()
    $envInfo += "## Build Environment"
    $envInfo += "Date: $(Get-Date -Format u)"
    $envInfo += "OS: $([System.Environment]::OSVersion.Version)"
    $envInfo += "Host: $env:COMPUTERNAME"
    $envInfo += "User: $env:USERNAME"
    $envInfo += "IsElevated: $([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
    $envInfo += ""
    $envInfo += "### .NET SDK"
    $envInfo += (dotnet --info 2>&1 | Out-String)
    $envInfo += ""
    $envInfo += "### .NET Framework"
    $reg = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue
    if ($reg) { $envInfo += "Release: $($reg.Release)" }
    $envInfo | Set-Content -LiteralPath $buildLog -Encoding UTF8
    Write-Host "Build environment log: $buildLog"
}

if ($envVersionOverridden) { $env:version = $originalVersion }
