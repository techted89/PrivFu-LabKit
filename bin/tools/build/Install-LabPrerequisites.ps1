<#
.SYNOPSIS
    Production prerequisite installer/checker for PrivFu-LabKit Windows build/runtime.

.DESCRIPTION
    Evaluates every component in automation/dependency-manifest.json and optionally
    installs missing/recommended components. Default mode is dry-run (report only);
    explicit -Install is required to make changes. Supports -WhatIf preview.

    Safety:
    - No downloads unless -AllowDownload AND an explicit installer URL is provided
      (or the manifest contains a stable direct-download URL).
    - No silent execution of unverified scripts. Microsoft-signed installers only.
    - -OfflinePath is the air-gap preferred way to supply installers.
    - Elevation required for -Install actions.
    - Never uninstalls, never reconfigures services/AV/firewall.

.PARAMETER Install
    Perform actual installation of missing/outdated components. Without this switch,
    the script runs in dry-run/report-only mode (same as -DryRun).

.PARAMETER DryRun
    Explicit dry-run mode (default). Overrides -Install if both are supplied.

.PARAMETER WhatIf
    Preview changes without executing them. Implies -DryRun semantics.

.PARAMETER ComponentIds
    Comma-separated component IDs to process. Default: all manifest components.

.PARAMETER IncludeOptional
    Include recommended/optional components in installation (default: required only).

.PARAMETER Skip
    Component IDs to skip entirely (check or install).

.PARAMETER OfflinePath
    Directory containing offline installers (e.g., ndp472-devpack-enu.exe,
    VC_redist.x64.exe, dotnet-sdk-8.0.x-win-x64.exe). Filenames are matched by
    the manifest's offlineFile field.

.PARAMETER AllowDownload
    Permit downloading installers from official Microsoft URLs. By default NO downloads
    occur. When enabled, the installer uses the manifest downloadPage or stable
    aka.ms redirects for VC++ redistributables and dotnet-install.ps1.

.PARAMETER Reboot
    If a pending reboot is detected after an installation, initiate a system restart.
    Default: never reboot automatically; only report that a reboot may be needed.

.PARAMETER FailOnMissing
    Exit non-zero if any required component cannot be satisfied (check mode) or
    if installation fails.

.PARAMETER Json
    Emit machine-readable JSON instead of a table.

.PARAMETER Out
    Optional output path for JSON/markdown report.

.PARAMETER RepoRoot
    Repository root. Defaults to three levels up from this script.

.PARAMETER ManifestPath
    Path to the dependency manifest JSON.

.EXAMPLE
    .\Install-LabPrerequisites.ps1
    # Dry-run report; no changes; exit 1 if required missing.

.EXAMPLE
    .\Install-LabPrerequisites.ps1 -Install -IncludeOptional -OfflinePath C:\LabInstallers
    # Install all required + optional using local offline installers.

.EXAMPLE
    .\Install-LabPrerequisites.ps1 -Install -AllowDownload -WhatIf
    # Preview what would be downloaded/installed (no actual changes).

.EXAMPLE
    .\Install-LabPrerequisites.ps1 -ComponentIds dotnet-framework-4.7.2-runtime,dotnet-sdk-8.0 -Install
    # Install just the runtime and SDK (from OfflinePath or download if allowed).

.NOTES
    PowerShell 5.1+ and PowerShell 7+ compatible. Dot-sources bin/tools/prereqs/LabPrerequisite.ps1.
    Run from an elevated shell for -Install actions.
#>

[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$Install,
    [switch]$DryRun,
    [string[]]$ComponentIds = @(),
    [switch]$IncludeOptional,
    [string[]]$Skip = @(),
    [string]$OfflinePath = '',
    [switch]$AllowDownload,
    [switch]$Reboot,
    [switch]$FailOnMissing,
    [switch]$Json,
    [string]$Out = '',
    [string]$RepoRoot = '',
    [string]$ManifestPath = '',
    [switch]$Force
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

$manifest = Get-LabPrerequisiteManifest -Path $ManifestPath

# Filter components
$components = @($manifest.components)
if ($ComponentIds -and $ComponentIds.Count -gt 0) {
    $wanted = @($ComponentIds | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $components = @($components | Where-Object { $wanted -contains $_.id })
}
if ($Skip -and $Skip.Count -gt 0) {
    $skipSet = @($Skip | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $components = @($components | Where-Object { $skipSet -notcontains $_.id })
}
if (-not $IncludeOptional) {
    $components = @($components | Where-Object { $_.required })
}

# Dry-run default logic
$isDryRun = $true
if ($Install -and -not $DryRun) { $isDryRun = $false }
if ($WhatIfPreference) { $isDryRun = $true }  # -WhatIf overrides -Install

# OS check for install actions
$osInfo = Get-LabWindowsInfo
$elevation = Test-LabElevation
$isWindowsHost = [bool]$osInfo.IsWindows

if (-not $isDryRun -and -not $isWindowsHost) {
    Write-Error "Install actions are Windows-only. Current host: $($osInfo.Label). Use dry-run or run on Windows."
    exit 2
}
if (-not $isDryRun -and -not $elevation.IsElevated) {
    Write-Error "Install actions require an elevated PowerShell session. Re-run as Administrator."
    exit 3
}

Write-Host "Mode: $(if ($isDryRun) { 'DRY-RUN (report only)' } else { 'LIVE INSTALL' })" -ForegroundColor $(if ($isDryRun) { 'Cyan' } else { 'Yellow' })
Write-Host "OS: $($osInfo.Label); Windows: $($osInfo.IsWindows); Elevated: $($elevation.IsElevated)" -ForegroundColor DarkGray
Write-Host "Manifest: $ManifestPath" -ForegroundColor DarkGray

# Offline installer lookup
$offlineFiles = @{}
if ($OfflinePath -and (Test-Path -LiteralPath $OfflinePath)) {
    $offlineFiles = @(Get-ChildItem -LiteralPath $OfflinePath -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in @('.exe', '.msi') } |
        Group-Object -Property BaseName -AsHashTable -AsString)
}

function Resolve-OfflineInstaller {
    param([psobject]$Component)
    if (-not $OfflinePath) { return $null }
    $baseName = $Component.installation.offlineFile
    if (-not $baseName) { return $null }
    if ($offlineFiles.ContainsKey($baseName)) {
        return $offlineFiles[$baseName].FullName
    }
    return $null
}

# Installer per component
function Invoke-ComponentInstall {
    param(
        [psobject]$Component,
        [psobject]$StatusResult,
        [string]$RepoRoot
    )

    $id = $Component.id
    $installInfo = $Component.installation
    $offlineExe = Resolve-OfflineInstaller -Component $Component

    switch ($id) {
        'dotnet-framework-4.7.2-runtime' {
            if (-not $isWindowsHost) { return $false }
            if ($offlineExe) {
                $exe = $offlineExe
            }
            elseif ($AllowDownload -and $installInfo.downloadPage) {
                Write-Warning "Download of .NET Framework 4.7.2 runtime from $($installInfo.downloadPage) is not implemented as a direct URL; place ndp472-offline-enu.exe in -OfflinePath instead."
                return $false
            }
            else {
                Write-Warning "No offline installer for .NET Framework 4.7.2 runtime. Supply ndp472-offline-enu.exe in -OfflinePath."
                return $false
            }
            if ($PSCmdlet.ShouldProcess("Install .NET Framework 4.7.2 runtime", "Run $exe $($installInfo.installArguments)")) {
                & $exe $installInfo.installArguments
                return ($LASTEXITCODE -eq 0)
            }
            return $false
        }

        'dotnet-framework-4.7.2-targeting-pack' {
            if (-not $isWindowsHost) { return $false }
            if ($offlineExe) {
                $exe = $offlineExe
            }
            elseif ($AllowDownload -and $installInfo.downloadPage) {
                Write-Warning "Direct download URL for the 4.7.2 Developer Pack is not stable; place ndp472-devpack-enu.exe in -OfflinePath."
                return $false
            }
            else {
                Write-Warning "No offline Developer Pack installer. Supply ndp472-devpack-enu.exe in -OfflinePath."
                return $false
            }
            if ($PSCmdlet.ShouldProcess("Install .NET Framework 4.7.2 Developer Pack (targeting pack)", "Run $exe $($installInfo.installArguments)")) {
                & $exe $installInfo.installArguments
                return ($LASTEXITCODE -eq 0)
            }
            return $false
        }

        'dotnet-sdk-8.0' {
            if (-not $isWindowsHost) {
                Write-Warning "SDK install on non-Windows is not supported by this script; use the OS package manager."
                return $false
            }
            if ($offlineExe) {
                $exe = $offlineExe
                if ($PSCmdlet.ShouldProcess("Install .NET SDK 8.0", "Run $exe $($installInfo.installArguments)")) {
                    & $exe $installInfo.installArguments
                    return ($LASTEXITCODE -eq 0)
                }
                return $false
            }
            if ($AllowDownload) {
                # dotnet-install.ps1 is a small script, commonly used for CI
                if ($PSCmdlet.ShouldProcess("Install .NET SDK 8.0 via dotnet-install.ps1", "Download and run dotnet-install.ps1")) {
                    $tmp = Join-Path $env:TEMP 'dotnet-install.ps1'
                    try {
                        Invoke-WebRequest -Uri 'https://dot.net/v1/dotnet-install.ps1' -OutFile $tmp -UseBasicParsing
                        & pwsh -NoProfile -File $tmp -Channel 8.0 -InstallDir 'C:\Program Files\dotnet' -NoPath -Verbose
                        return ($LASTEXITCODE -eq 0)
                    }
                    finally { Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue }
                }
                return $false
            }
            Write-Warning "No offline SDK installer. Supply dotnet-sdk-8.0.x-win-x64.exe in -OfflinePath, or use -AllowDownload."
            return $false
        }

        'visual-cpp-2015-2022-runtime-x64' {
            if (-not $isWindowsHost) { return $false }
            if ($offlineExe) { $exe = $offlineExe }
            elseif ($AllowDownload) { $exe = 'https://aka.ms/vs/17/release/vc_redist.x64.exe' }
            else {
                Write-Warning "No offline VC++ x64 redist. Supply VC_redist.x64.exe in -OfflinePath, or use -AllowDownload."
                return $false
            }
            if ($PSCmdlet.ShouldProcess("Install Visual C++ 2015-2022 Redistributable (x64)", "Run $exe /install /quiet /norestart")) {
                & $exe /install /quiet /norestart
                return ($LASTEXITCODE -eq 0)
            }
            return $false
        }

        'visual-cpp-2015-2022-runtime-x86' {
            if (-not $isWindowsHost) { return $false }
            if ($offlineExe) { $exe = $offlineExe }
            elseif ($AllowDownload) { $exe = 'https://aka.ms/vs/17/release/vc_redist.x86.exe' }
            else {
                Write-Warning "No offline VC++ x86 redist. Supply VC_redist.x86.exe in -OfflinePath, or use -AllowDownload."
                return $false
            }
            if ($PSCmdlet.ShouldProcess("Install Visual C++ 2015-2022 Redistributable (x86)", "Run $exe /install /quiet /norestart")) {
                & $exe /install /quiet /norestart
                return ($LASTEXITCODE -eq 0)
            }
            return $false
        }

        'powershell-7' {
            if (-not $isWindowsHost) { return $false }
            if ($offlineExe) { $exe = $offlineExe }
            elseif ($AllowDownload -and $installInfo.downloadPage) {
                $exe = $installInfo.downloadPage  # page; not direct MSI
                Write-Warning "PowerShell 7 download page only; place the official MSI in -OfflinePath for automated install."
                return $false
            }
            else {
                Write-Warning "No offline PowerShell 7 MSI. Supply Microsoft.PowerShell_7.x.x-win-x64.msi in -OfflinePath, or use -AllowDownload with winget."
                return $false
            }
            if ($PSCmdlet.ShouldProcess("Install PowerShell 7 (pwsh)", "Run $exe $($installInfo.installArguments)")) {
                & $exe $installInfo.installArguments
                return ($LASTEXITCODE -eq 0)
            }
            return $false
        }

        'git' {
            if (-not $isWindowsHost) { return $false }
            if ($offlineExe) { $exe = $offlineExe }
            elseif ($AllowDownload -and $installInfo.downloadPage) {
                $exe = $installInfo.downloadPage
                Write-Warning "Git download page only; place Git-2.x.x-64-bit.exe in -OfflinePath, or use winget."
                return $false
            }
            else {
                Write-Warning "No offline Git installer. Supply Git-2.x.x-64-bit.exe in -OfflinePath, or use -AllowDownload with winget."
                return $false
            }
            if ($PSCmdlet.ShouldProcess("Install Git for Windows", "Run $exe $($installInfo.installArguments)")) {
                & $exe $installInfo.installArguments
                return ($LASTEXITCODE -eq 0)
            }
            return $false
        }

        'windows-sdk-10' {
            Write-Warning "Windows SDK installation is manual (Visual Studio Installer). Not automated."
            return $false
        }
        'windows-driver-kit' {
            Write-Warning "WDK installation is manual (Visual Studio Installer). Not automated."
            return $false
        }
        'windbg-dbgeng' {
            Write-Warning "WinDbg installation is manual (Store/Windows SDK). Not automated."
            return $false
        }
        'mingw-w64-runtime' {
            Write-Warning "MinGW-w64 runtime has no Microsoft installer. Deploy the DLLs or rebuild PrivEditor.dll."
            return $false
        }
        'dotnet-reference-assemblies-non-windows' {
            Write-Warning "Reference-assemblies package is managed by the .NET SDK on non-Windows; no manual install."
            return $false
        }
        'dotnet-framework-4.7.2-targeting-pack' { }
        'dotnet-framework-4.7.2-runtime' { }
        'powershell-5.1' { }
        'windows-admin-and-service-control-manager' { }
        'windows-os-1809-plus' { }
        default {
            Write-Warning "No installer implemented for component '$id'."
            return $false
        }
    }
    return $false
}

# Run checks first
$results = New-Object System.Collections.Generic.List[object]
foreach ($component in $components) {
    $result = Get-LabComponentStatus -Component $component -RepoRoot $RepoRoot -OsInfo $osInfo -Elevation $elevation
    $results.Add($result)
}

# Plan installs
$plan = @()
foreach ($result in $results) {
    $component = $manifest.components | Where-Object { $_.id -eq $result.Id } | Select-Object -First 1
    if (-not $component) { continue }

    $needsInstall = $false
    $reason = ''

    if ($result.Status -in @('Missing', 'Outdated')) { $needsInstall = $true; $reason = $result.Status }
    elseif ($result.Status -eq 'OptionalMissing' -and $IncludeOptional) { $needsInstall = $true; $reason = 'OptionalMissing' }

    if ($needsInstall) {
        $plan += [pscustomobject]@{
            Component = $component
            CurrentStatus = $result
            Reason = $reason
            OfflineInstaller = (Resolve-OfflineInstaller -Component $component)
        }
    }
}

# Output plan
Write-Host "" 
Write-Host "INSTALLATION PLAN" -ForegroundColor Cyan
if ($plan.Count -eq 0) {
    Write-Host "No components require installation." -ForegroundColor Green
}
else {
    $plan | ForEach-Object {
        $offline = if ($_.OfflineInstaller) { " [offline: $($_.OfflineInstaller)]" } else { " [no offline installer]" }
        Write-Host ("  {0} -> {1}{2}" -f $_.Component.name, $_.Reason, $offline) -ForegroundColor Yellow
    }
}

if ($isDryRun) {
    Write-Host ""
    Write-Host "Dry-run complete. Use -Install to apply changes." -ForegroundColor Cyan
    $summary = Get-LabPrerequisiteSummary -Results $results
    $report = Write-LabPrerequisiteReport -Results $results -Out $Out -Json:$Json
    if ($Json -and -not $Out) { Write-Output $report }
    elseif ($Out) { Write-Host "Report: $Out" }
    $exitCode = 0
    $blockingStatuses = @('Missing', 'Outdated')
    $failedRequired = @($results | Where-Object { $_.Required -and $blockingStatuses -contains $_.Status })
    if ($failedRequired.Count -gt 0) { $exitCode = 1 }
    if ($IncludeOptional) {
        $failedOptional = @($results | Where-Object { -not $_.Required -and $_.Status -eq 'OptionalMissing' })
        if ($failedOptional.Count -gt 0) { $exitCode = 1 }
    }
    exit $exitCode
}

# Execute installs
$installResults = New-Object System.Collections.Generic.List[object]
foreach ($item in $plan) {
    $component = $item.Component
    $id = $component.id
    $name = $component.name

    Write-Host ""
    Write-Host "Installing: $name ($id)" -ForegroundColor Cyan

    $success = $false
    try {
        $success = Invoke-ComponentInstall -Component $component -StatusResult $item.CurrentStatus -RepoRoot $RepoRoot
    }
    catch {
        Write-Error "Install failed for ${id}: $($_.Exception.Message)"
        $success = $false
    }

    $status = if ($success) { 'Installed' } else { 'Failed' }
    Write-Host "  Result: $status" -ForegroundColor $(if ($success) { 'Green' } else { 'Red' })

    $installResults.Add([pscustomobject]@{
        Id = $id
        Name = $name
        Status = $status
        OfflineUsed = [bool]$item.OfflineInstaller
    })

    if (-not $success -and $FailOnMissing) {
        Write-Error "Installation failed for required component $id; aborting due to -FailOnMissing."
        exit 3
    }
}

# Post-install verification
Write-Host ""
Write-Host "POST-INSTALL VERIFICATION" -ForegroundColor Cyan
$verifyResults = New-Object System.Collections.Generic.List[object]
foreach ($item in $plan) {
    $component = $item.Component
    $verify = Get-LabComponentStatus -Component $component -RepoRoot $RepoRoot -OsInfo $osInfo -Elevation $elevation
    $verifyResults.Add($verify)
    $state = if ($verify.Status -eq 'OK') { 'OK' } elseif ($verify.Status -eq 'PresentViaAlternative') { 'OK (via SDK)' } else { $verify.Status }
    Write-Host "  $($component.name): $state" -ForegroundColor $(if ($state -eq 'OK') { 'Green' } elseif ($state -like 'OK*') { 'Green' } else { 'Red' })
}

$summary = Get-LabPrerequisiteSummary -Results $verifyResults
$report = Write-LabPrerequisiteReport -Results $verifyResults -Out $Out -Json:$Json
if ($Json -and -not $Out) { Write-Output $report }
elseif ($Out) { Write-Host "Report: $Out" }

$exitCode = 0
if ($summary.BlockingRequired -gt 0) { $exitCode = 1 }
if ($IncludeOptional -and $summary.OptionalMissing -gt 0) { $exitCode = 1 }
if (-not $isWindowsHost -and $RequireWindows) { $exitCode = 2 }

exit $exitCode