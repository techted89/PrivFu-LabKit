<#
.SYNOPSIS
    Shared read-only detection and reporting helpers for PrivFu-LabKit prerequisite checks.

.DESCRIPTION
    Dot-sourced by Test-LabPrerequisites.ps1 (checker) and Install-LabPrerequisites.ps1
    (installer). Every detection function is non-destructive: registry reads, file/version
    reads, command lookups, and optional temporary build probes. No function writes to the
    registry, installs software, starts/stops services, or modifies ACLs.

    The manifest is automation/dependency-manifest.json relative to the repository root.

.NOTES
    PowerShell 5.1+ compatible. Windows-only detection returns NotApplicable on non-Windows
    hosts so the checker can run in Linux CI without failing on platform-specific items.
#>

# ---------------------------------------------------------------------------
# Paths and small utilities
# ---------------------------------------------------------------------------

function Get-LabRepoRoot {
    [CmdletBinding()]
    param([string]$StartDir)

    if ($StartDir) {
        $anchor = $StartDir
    }
    elseif ($PSScriptRoot) {
        # bin/tools/prereqs or bin/tools/build -> repository root is three levels up.
        $anchor = $PSScriptRoot
    }
    else {
        $anchor = (Get-Location).Path
    }

    $root = $anchor
    for ($i = 0; $i -lt 3; $i++) {
        $parent = Split-Path -Parent $root
        if (-not $parent -or $parent -eq $root) { break }
        $root = $parent
    }
    return $root
}

function Get-LabDefaultManifestPath {
    [CmdletBinding()]
    param([string]$RepoRoot)

    if (-not $RepoRoot) { $RepoRoot = Get-LabRepoRoot }
    return (Join-Path $RepoRoot 'automation/dependency-manifest.json')
}

function Test-LabIsWindows {
    [CmdletBinding()]
    param()
    if ($PSVersionTable.PSEdition -eq 'Desktop') { return $true }
    if (Test-Path -LiteralPath variable:IsWindows) { return [bool]$IsWindows }
    return $false
}

function Get-LabNuGetPackagesRoot {
    [CmdletBinding()]
    param()

    if ($env:NUGET_PACKAGES) { return $env:NUGET_PACKAGES }
    if (Test-LabIsWindows) {
        if ($env:USERPROFILE) { return (Join-Path $env:USERPROFILE '.nuget\packages') }
        return (Join-Path $env:ProgramData '.nuget\packages')
    }
    $homePath = $env:HOME
    if (-not $homePath) { $homePath = [Environment]::GetFolderPath('UserProfile') }
    return (Join-Path $homePath '.nuget\packages')
}

function New-LabPrerequisiteResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][psobject]$Component,
        [Parameter(Mandatory)][string]$Status,
        [string]$Detected = '',
        $Version = $null,
        [string]$Architecture = '',
        [string]$Detail = '',
        [string]$Remediation = '',
        [string]$Source = ''
    )

    [pscustomobject]@{
        Id             = $Component.id
        Name           = $Component.name
        Category       = $Component.category
        Required       = [bool]$Component.required
        Recommended    = [bool]$Component.recommended
        Status         = $Status
        Detected       = $Detected
        Version        = $Version
        Architecture   = $Architecture
        Detail         = $Detail
        Remediation    = $Remediation
        Source         = $Source
        TimestampUtc   = (Get-Date).ToUniversalTime().ToString('o')
    }
}

function Get-LabRegistryValue {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Key,
        [string]$Value,
        [ValidateSet('Registry64', 'Registry32')][string]$View = 'Registry64'
    )

    if (-not (Test-LabIsWindows)) { return $null }
    try {
        $registryView = [Microsoft.Win32.RegistryView]::Registry64
        if ($View -eq 'Registry32') { $registryView = [Microsoft.Win32.RegistryView]::Registry32 }

        $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
            [Microsoft.Win32.RegistryHive]::LocalMachine,
            $registryView
        )
        try {
            $subKey = $baseKey.OpenSubKey($Key)
            if (-not $subKey) { return $null }
            try {
                if ($null -ne $Value) { return $subKey.GetValue($Value, $null) }
                return $true  # key exists
            }
            finally { $subKey.Close() }
        }
        finally { $baseKey.Close() }
    }
    catch { return $null }
}

function Test-LabRegistryKey {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Key,
        [ValidateSet('Registry64', 'Registry32')][string]$View = 'Registry64'
    )

    return ($null -ne (Get-LabRegistryValue -Key $Key -Value $null -View $View))
}

function Get-LabDotNetFrameworkRelease {
    [CmdletBinding()]
    param()

    $release = 0
    foreach ($view in @('Registry64', 'Registry32')) {
        $value = Get-LabRegistryValue -Key 'SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -Value 'Release' -View $view
        if ($null -ne $value) {
            try {
                $parsed = [int]$value
                if ($parsed -gt $release) { $release = $parsed }
            }
            catch { }
        }
    }
    return $release
}

function Get-LabDotNetFrameworkName {
    [CmdletBinding()]
    param([int]$Release = 0)

    if ($Release -ge 533320) { return '4.8.1 or later' }
    if ($Release -ge 528040) { return '4.8' }
    if ($Release -ge 461808) { return '4.7.2' }
    if ($Release -ge 461308) { return '4.7.1' }
    if ($Release -ge 460798) { return '4.7' }
    if ($Release -ge 394802) { return '4.6.2' }
    if ($Release -ge 394254) { return '4.6.1' }
    if ($Release -ge 393295) { return '4.6' }
    if ($Release -ge 379893) { return '4.5.2' }
    if ($Release -ge 378675) { return '4.5.1' }
    if ($Release -ge 378389) { return '4.5' }
    return 'no 4.x runtime detected'
}

function Test-LabFileVersion {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    if (-not (Test-LabIsWindows)) { return $null }
    try {
        return [System.Diagnostics.FileVersionInfo]::GetVersionFromFile($Path).FileVersion
    }
    catch { return $null }
}

function Get-LabVCRedistInfo {
    [CmdletBinding()]
    param([ValidateSet('x64', 'x86', 'arm64')][string]$Arch = 'x64')

    if (-not (Test-LabIsWindows)) {
        return [pscustomobject]@{ Installed = $false; Version = $null; Source = 'non-Windows'; RegistryKey = '' }
    }

    $view = 'Registry64'
    if ($Arch -eq 'x86') { $view = 'Registry32' }
    $runtimeKey = 'x64'
    if ($Arch -eq 'x86') { $runtimeKey = 'x86' }
    if ($Arch -eq 'arm64') { $runtimeKey = 'arm64' }
    $key = "SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\$runtimeKey"

    $installedRaw = Get-LabRegistryValue -Key $key -Value 'Installed' -View $view
    $version = Get-LabRegistryValue -Key $key -Value 'Version' -View $view
    $installed = $false
    if ($null -ne $installedRaw) {
        try { $installed = ([int]$installedRaw -eq 1) } catch { $installed = ($installedRaw -eq '1') }
    }

    $source = "registry:$key"
    if (-not $installed -or -not $version) {
        # Fall back to the runtime binary. x64/arm64 use System32; x86 uses SysWOW64.
        $dll = 'C:\Windows\System32\vcruntime140_1.dll'
        if ($Arch -eq 'x86') { $dll = 'C:\Windows\SysWOW64\vcruntime140_1.dll' }
        $fileVersion = Test-LabFileVersion -Path $dll
        if ($fileVersion) {
            $installed = $true
            $version = $fileVersion
            $source = "file:$dll"
        }
    }

    return [pscustomobject]@{
        Installed = $installed
        Version   = $version
        Source    = $source
        RegistryKey = $key
    }
}

function Test-LabVCRedist {
    [CmdletBinding()]
    param([ValidateSet('x64', 'x86', 'arm64')][string]$Arch = 'x64')

    $info = Get-LabVCRedistInfo -Arch $Arch
    $ok = $false
    if ($info.Installed -and $info.Version) {
        try {
            $parts = @($info.Version -split '[\.]')
            $major = [int]$parts[0]
            $ok = ($major -ge 14)
        }
        catch { $ok = $false }
    }
    return [pscustomobject]@{
        Installed = $info.Installed
        Version   = $info.Version
        SatisfiesMinimum14 = $ok
        Source    = $info.Source
        RegistryKey = $info.RegistryKey
    }
}

function Get-LabWindowsInfo {
    [CmdletBinding()]
    param()

    if (-not (Test-LabIsWindows)) {
        return [pscustomobject]@{ IsWindows = $false; BuildNumber = $null; ProductName = $null; DisplayVersion = $null; Label = 'non-Windows' }
    }

    $product = Get-LabRegistryValue -Key 'SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Value 'ProductName'
    $build = Get-LabRegistryValue -Key 'SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Value 'CurrentBuildNumber'
    $display = Get-LabRegistryValue -Key 'SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Value 'DisplayVersion'
    $buildNumber = 0
    if ($null -ne $build) { try { $buildNumber = [int]$build } catch { $buildNumber = 0 } }

    $caption = $null
    try { $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue; if ($os) { $caption = $os.Caption } } catch { }

    return [pscustomobject]@{
        IsWindows      = $true
        BuildNumber    = $buildNumber
        ProductName    = $product
        DisplayVersion = $display
        Caption        = $caption
        Label          = ('{0} (build {1})' -f $product, $buildNumber)
    }
}

function Test-LabElevation {
    [CmdletBinding()]
    param()

    if (-not (Test-LabIsWindows)) {
        return [pscustomobject]@{ IsWindows = $false; IsElevated = $false; Detail = 'non-Windows host; elevation is not applicable' }
    }
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        return [pscustomobject]@{
            IsWindows  = $true
            IsElevated = [bool]$isAdmin
            Detail     = ($(if ($isAdmin) { 'elevated' } else { 'not elevated' }) + ' as ' + $identity.Name)
        }
    }
    catch {
        return [pscustomobject]@{ IsWindows = $true; IsElevated = $false; Detail = "elevation check failed: $($_.Exception.Message)" }
    }
}

function Test-LabServiceControlManager {
    [CmdletBinding()]
    param()

    if (-not (Test-LabIsWindows)) {
        return [pscustomobject]@{ Available = $false; Detail = 'non-Windows host; SCM is not applicable' }
    }
    try {
        $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='Schedule'" -ErrorAction SilentlyContinue
        if ($service) {
            return [pscustomobject]@{ Available = $true; Detail = ("SCM reachable; RPCSS/Schedule state={0}" -f $service.State) }
        }
        $sc = & sc.exe query state= all 2>$null
        if ($LASTEXITCODE -eq 0 -and $sc) {
            return [pscustomobject]@{ Available = $true; Detail = 'SCM reachable via sc.exe' }
        }
        return [pscustomobject]@{ Available = $false; Detail = 'Service Control Manager not reachable' }
    }
    catch {
        return [pscustomobject]@{ Available = $false; Detail = "SCM check failed: $($_.Exception.Message)" }
    }
}

function Get-LabServiceStatus {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)

    if (-not (Test-LabIsWindows)) {
        return [pscustomobject]@{ Name = $Name; Exists = $false; State = 'NotApplicable' }
    }
    try {
        $service = Get-Service -Name $Name -ErrorAction SilentlyContinue
        if ($service) { return [pscustomobject]@{ Name = $Name; Exists = $true; State = [string]$service.Status } }
        return [pscustomobject]@{ Name = $Name; Exists = $false; State = 'Missing' }
    }
    catch {
        return [pscustomobject]@{ Name = $Name; Exists = $false; State = "Unknown: $($_.Exception.Message)" }
    }
}

# ---------------------------------------------------------------------------
# Manifest loading and schema validation
# ---------------------------------------------------------------------------

function Get-LabPrerequisiteManifest {
    [CmdletBinding()]
    param([string]$Path)

    if (-not $Path) { $Path = Get-LabDefaultManifestPath }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Prerequisite manifest not found: $Path"
    }

    try {
        $manifest = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    }
    catch {
        throw "Prerequisite manifest is not valid JSON ($Path): $($_.Exception.Message)"
    }

    foreach ($property in @('manifestVersion', 'components', 'buildToolchain', 'exitCodes')) {
        if (-not $manifest.PSObject.Properties[$property]) {
            throw "Prerequisite manifest missing required property '$property': $Path"
        }
    }
    if (-not $manifest.components -or @($manifest.components).Count -eq 0) {
        throw "Prerequisite manifest has no components: $Path"
    }

    $seen = @{}
    foreach ($component in @($manifest.components)) {
        foreach ($property in @('id', 'name', 'required', 'architectures', 'versions', 'detection', 'installation', 'prereqCommands', 'safety')) {
            if (-not $component.PSObject.Properties[$property]) {
                throw "Component '$($component.id)' is missing required property '$property'"
            }
        }
        if ($seen.ContainsKey($component.id)) { throw "Duplicate component id '$($component.id)' in $Path" }
        $seen[$component.id] = $true
        if (-not $component.required -and -not $component.recommended) {
            # Optional-but-not-recommended components are allowed; only warn in verbose callers.
        }
    }

    return $manifest
}

# ---------------------------------------------------------------------------
# Per-component detection (read-only)
# ---------------------------------------------------------------------------

function Get-LabComponentStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][psobject]$Component,
        [string]$RepoRoot,
        [psobject]$OsInfo,
        [psobject]$Elevation
    )

    if (-not $RepoRoot) { $RepoRoot = Get-LabRepoRoot }
    if (-not $OsInfo) { $OsInfo = Get-LabWindowsInfo }
    if (-not $Elevation) { $Elevation = Test-LabElevation }

    $isWindowsHost = [bool]$OsInfo.IsWindows
    $componentId = $Component.id

    switch ($componentId) {
        'dotnet-framework-4.7.2-runtime' {
            if (-not $isWindowsHost) {
                return New-LabPrerequisiteResult -Component $Component -Status 'NotApplicable' `
                    -Detected 'non-Windows host' `
                    -Detail '.NET Framework is a Windows runtime; Linux builds use the reference-assemblies package instead.' `
                    -Remediation 'Build on Windows with 4.7.2 or use Build-Cookbook.ps1 (Linux cross-compile).' `
                    -Source 'registry'
            }
            $release = Get-LabDotNetFrameworkRelease
            $name = Get-LabDotNetFrameworkName -Release $release
            if ($release -ge 461808) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $name -Version $release `
                    -Architecture 'x64/x86/arm64' -Detail ("Release={0} satisfies 4.7.2 (>= 461808)." -f $release) -Source 'registry'
            }
            $status = if ($release -gt 0) { 'Outdated' } else { 'Missing' }
            return New-LabPrerequisiteResult -Component $Component -Status $status -Detected $name -Version $release `
                -Architecture 'x64/x86/arm64' `
                -Detail ("Release={0} is below 4.7.2 (461808)." -f $release) `
                -Remediation 'Install .NET Framework 4.7.2 or a newer 4.x runtime with an offline installer/Windows Update.' `
                -Source 'registry'
        }

        'dotnet-framework-4.7.2-targeting-pack' {
            $packPaths = @()
            if ($env:ProgramFiles) {
                $packPaths += (Join-Path $env:ProgramFiles 'Reference Assemblies\Microsoft\Framework\.NETFramework\v4.7.2')
            }
            if (${env:ProgramFiles(x86)}) {
                $packPaths += (Join-Path ${env:ProgramFiles(x86)} 'Reference Assemblies\Microsoft\Framework\.NETFramework\v4.7.2')
            }
            $foundPath = $null
            foreach ($path in $packPaths) {
                if ((Test-Path -LiteralPath (Join-Path $path 'mscorlib.dll')) -and
                    (Test-Path -LiteralPath (Join-Path $path 'System.dll'))) {
                    $foundPath = $path
                    break
                }
            }

            $nugetRoot = Get-LabNuGetPackagesRoot
            $packagePath = Join-Path $nugetRoot 'microsoft.netframework.referenceassemblies.net472\1.0.3\build\.NETFramework\v4.7.2'
            $packageOk = (Test-Path -LiteralPath (Join-Path $packagePath 'mscorlib.dll'))

            if ($foundPath) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $foundPath `
                    -Detail 'Targeting pack reference assemblies found (mscorlib.dll + System.dll).' -Source 'filesystem'
            }
            if ($packageOk) {
                return New-LabPrerequisiteResult -Component $Component -Status 'PresentViaAlternative' `
                    -Detected $packagePath -Architecture 'x64/x86' `
                    -Detail 'No on-disk 4.7.2 targeting pack, but Microsoft.NETFramework.ReferenceAssemblies 1.0.3 is cached; the SDK can build net472.' `
                    -Remediation 'No action for builds. On a Windows dev machine, install the 4.7.2 Developer Pack for a permanent targeting pack.' `
                    -Source 'nuget-cache'
            }
            $status = 'Missing'
            return New-LabPrerequisiteResult -Component $Component -Status $status `
                -Detected 'not found' -Architecture 'x64/x86' `
                -Detail 'Reference assemblies for .NETFramework v4.7.2 were not found on disk or in the NuGet cache.' `
                -Remediation 'Install the .NET Framework 4.7.2 Developer Pack (or the VS Installer "4.7.2 targets" component), or ensure the reference-assemblies package is restored.' `
                -Source 'filesystem+nuget-cache'
        }

        'dotnet-sdk-8.0' {
            if (-not (Get-Command -Name dotnet -ErrorAction SilentlyContinue)) {
                return New-LabPrerequisiteResult -Component $Component -Status 'Missing' -Detected 'dotnet not found' `
                    -Detail 'The dotnet CLI is not on PATH.' `
                    -Remediation 'Install the .NET SDK 8.0.x (installer or dotnet-install) and ensure dotnet.exe is on PATH.' `
                    -Source 'command'
            }
            $raw = @(& dotnet --list-sdks 2>$null)
            $sdks = @($raw | Where-Object { $_ -and $_ -match '^8\.' })
            if ($sdks.Count -gt 0) {
                $versions = (@($sdks) -join ', ')
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected 'dotnet CLI' -Version $versions `
                    -Architecture 'x64/arm64' -Detail ("SDK 8.0.x found: {0}" -f $versions) -Source 'command'
            }
            $all = @($raw | Where-Object { $_ }) -join '; '
            return New-LabPrerequisiteResult -Component $Component -Status 'Missing' -Detected 'dotnet CLI present' `
                -Detail ("No 8.0.x SDK listed. Installed SDKs: {0}" -f $all) `
                -Remediation 'Install the .NET SDK 8.0.x (offline installer or dotnet-install -Channel 8.0).' `
                -Source 'command'
        }

        'powershell-5.1' {
            $version = $PSVersionTable.PSVersion.ToString()
            $edition = $PSVersionTable.PSEdition
            if ([version]$PSVersionTable.PSVersion -ge [version]'5.1') {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected "$edition $version" `
                    -Detail 'Current PowerShell host meets the 5.1+ requirement.' -Source 'host'
            }
            return New-LabPrerequisiteResult -Component $Component -Status 'Outdated' -Detected "$edition $version" `
                -Detail 'PowerShell is older than 5.1.' `
                -Remediation 'Use Windows PowerShell 5.1 or install PowerShell 7+.' -Source 'host'
        }

        'windows-admin-and-service-control-manager' {
            $scm = Test-LabServiceControlManager
            if (-not $isWindowsHost) {
                return New-LabPrerequisiteResult -Component $Component -Status 'NotApplicable' -Detected 'non-Windows host' `
                    -Detail 'Admin/SCM requirements are Windows-specific.' -Remediation 'Run the Windows installer/check on a Windows host.' -Source 'host'
            }
            if (-not $scm.Available) {
                return New-LabPrerequisiteResult -Component $Component -Status 'Missing' -Detected 'SCM unreachable' `
                    -Detail $scm.Detail -Remediation 'Verify the Service Control Manager is running and RPC/WMI is available.' -Source 'scm'
            }
            $elevatedText = if ($Elevation.IsElevated) { 'elevated' } else { 'not elevated' }
            return New-LabPrerequisiteResult -Component $Component -Status 'OK' `
                -Detected ("SCM reachable; {0}" -f $elevatedText) `
                -Detail ('{0} Read-only checks work unelevated; -Install requires an elevated shell.' -f $scm.Detail) `
                -Remediation ('Run -Install from an elevated PowerShell session.' -f '') `
                -Source 'host+scm'
        }

        'windows-os-1809-plus' {
            if (-not $isWindowsHost) {
                return New-LabPrerequisiteResult -Component $Component -Status 'NotApplicable' -Detected 'non-Windows host' `
                    -Detail 'OS build floor is Windows-specific.' -Remediation 'Evaluate on Windows 10 1809+.' -Source 'registry'
            }
            $build = [int]$OsInfo.BuildNumber
            if ($build -ge 17763) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $OsInfo.Label -Version $build `
                    -Architecture 'x64/arm64' -Detail 'Build >= 17763 (Windows 10 1809 / Server 2019) satisfies the lab floor.' -Source 'registry'
            }
            return New-LabPrerequisiteResult -Component $Component -Status 'Outdated' -Detected $OsInfo.Label -Version $build `
                -Architecture 'x64/arm64' `
                -Detail ("Build {0} is below the supported lab floor 17763 (Windows 10 1809 / Server 2019)." -f $build) `
                -Remediation 'Install the latest Windows cumulative update / supported OS build. .NET Framework 4.7.2 can be installed on older out-of-support OSes, but the lab is not validated there.' `
                -Source 'registry'
        }

        'visual-cpp-2015-2022-runtime-x64' {
            if (-not $isWindowsHost) {
                return New-LabPrerequisiteResult -Component $Component -Status 'NotApplicable' -Detected 'non-Windows host' `
                    -Detail 'VC++ runtime is Windows-only.' -Remediation 'Install on the Windows target.' -Source 'registry'
            }
            $info = Test-LabVCRedist -Arch 'x64'
            if ($info.SatisfiesMinimum14) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $info.Source -Version $info.Version `
                    -Architecture 'x64' -Detail 'VC++ 2015-2022 x64 runtime 14.x is registered/available.' -Source 'registry+file'
            }
            return New-LabPrerequisiteResult -Component $Component -Status 'OptionalMissing' -Detected $info.Source -Version $info.Version `
                -Architecture 'x64' `
                -Detail 'VC++ x64 14.x was not found. Current managed PoCs do not load it; native MSVC rebuilds need it.' `
                -Remediation 'Install VC_redist.x64.exe /install /quiet /norestart (or use -OfflinePath) when building native MSVC code.' `
                -Source 'registry+file'
        }

        'visual-cpp-2015-2022-runtime-x86' {
            if (-not $isWindowsHost) {
                return New-LabPrerequisiteResult -Component $Component -Status 'NotApplicable' -Detected 'non-Windows host' `
                    -Detail 'VC++ runtime is Windows-only.' -Remediation 'Install on the Windows target.' -Source 'registry'
            }
            $info = Test-LabVCRedist -Arch 'x86'
            if ($info.SatisfiesMinimum14) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $info.Source -Version $info.Version `
                    -Architecture 'x86' -Detail 'VC++ 2015-2022 x86 runtime 14.x is registered/available.' -Source 'registry+file'
            }
            return New-LabPrerequisiteResult -Component $Component -Status 'OptionalMissing' -Detected $info.Source -Version $info.Version `
                -Architecture 'x86' `
                -Detail 'VC++ x86 14.x was not found. Current x86 PoCs are managed; native x86 MSVC builds need it.' `
                -Remediation 'Install VC_redist.x86.exe /install /quiet /norestart when building native x86 components.' `
                -Source 'registry+file'
        }

        'mingw-w64-runtime' {
            if (-not $isWindowsHost) {
                return New-LabPrerequisiteResult -Component $Component -Status 'NotApplicable' -Detected 'non-Windows host' `
                    -Detail 'Windows DLL deployment check.' -Remediation 'Run on Windows.' -Source 'filesystem'
            }
            $libDir = Join-Path $RepoRoot 'bin/windows-x64/Libraries'
            $gcc = Join-Path $libDir 'libgcc_s_seh-1.dll'
            $stdc = Join-Path $libDir 'libstdc++-6.dll'
            $haveGcc = Test-Path -LiteralPath $gcc
            $haveStdc = Test-Path -LiteralPath $stdc
            if ($haveGcc -and $haveStdc) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $libDir `
                    -Architecture 'x64' -Detail 'MinGW runtime DLLs are present beside PrivEditor.dll.' -Source 'filesystem'
            }
            return New-LabPrerequisiteResult -Component $Component -Status 'OptionalMissing' `
                -Detected ("gcc={0}; stdc++={1}" -f $haveGcc, $haveStdc) -Architecture 'x64' `
                -Detail 'PrivEditor.dll imports libgcc_s_seh-1.dll and libstdc++-6.dll, which are not present in bin/windows-x64/Libraries. It will not load until they are deployed or the DLL is rebuilt.' `
                -Remediation 'Deploy the matching MinGW-w64 x86_64 runtime beside PrivEditor.dll, or rebuild PrivEditor.dll with MSVC/static runtime.' `
                -Source 'filesystem'
        }

        'dotnet-reference-assemblies-non-windows' {
            if ($isWindowsHost) {
                return New-LabPrerequisiteResult -Component $Component -Status 'NotApplicable' -Detected 'Windows host' `
                    -Detail 'This package is a non-Windows build convenience; the OS targeting pack applies on Windows.' `
                    -Remediation 'No action on Windows.' -Source 'nuget-cache'
            }
            $nugetRoot = Get-LabNuGetPackagesRoot
            $packagePath = Join-Path $nugetRoot 'microsoft.netframework.referenceassemblies.net472\1.0.3\build\.NETFramework\v4.7.2'
            if (Test-Path -LiteralPath (Join-Path $packagePath 'mscorlib.dll')) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $packagePath `
                    -Detail 'Reference-assemblies package is cached; net472 cross-builds are available.' -Source 'nuget-cache'
            }
            return New-LabPrerequisiteResult -Component $Component -Status 'Unknown' -Detected 'not cached' `
                -Architecture 'any' `
                -Detail 'Package is not cached. Build-Cookbook.ps1 preflight will attempt restore/probe and may download it; a successful net472 build is the real proof.' `
                -Remediation 'Run Build-Cookbook.ps1 (it probes/restores) or pre-restore the package.' `
                -Source 'nuget-cache'
        }

        'windows-sdk-10' {
            if (-not $isWindowsHost) {
                return New-LabPrerequisiteResult -Component $Component -Status 'NotApplicable' -Detected 'non-Windows host' `
                    -Detail 'Windows SDK is Windows-only.' -Remediation 'Install on Windows if needed.' -Source 'registry'
            }
            $kitsRoot = Get-LabRegistryValue -Key 'SOFTWARE\Microsoft\Windows Kits\Installed Roots' -Value 'KitsRoot10'
            if ($kitsRoot) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $kitsRoot `
                    -Detail 'Windows SDK KitsRoot10 is registered.' -Source 'registry'
            }
            return New-LabPrerequisiteResult -Component $Component -Status 'OptionalMissing' -Detected 'KitsRoot10 not found' `
                -Detail 'Windows SDK is not installed. It is optional for the net472 cookbook build.' `
                -Remediation 'Install the Windows SDK component via Visual Studio Installer if advanced builds/signing need it.' -Source 'registry'
        }

        'windows-driver-kit' {
            if (-not $isWindowsHost) {
                return New-LabPrerequisiteResult -Component $Component -Status 'NotApplicable' -Detected 'non-Windows host' `
                    -Detail 'WDK is Windows-only.' -Remediation 'Install on Windows if needed.' -Source 'registry'
            }
            $includeRoot = Get-LabRegistryValue -Key 'SOFTWARE\Microsoft\Windows Kits\Include' -Value $null
            if ($includeRoot) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected 'Windows Kits\Include present' `
                    -Detail 'WDK include root is registered (driver build capability).' -Source 'registry'
            }
            return New-LabPrerequisiteResult -Component $Component -Status 'OptionalMissing' -Detected 'Include root not found' `
                -Detail 'WDK is not installed; PrivManDrv is not built in this repository anyway.' `
                -Remediation 'Install the WDK via Visual Studio Installer only if developing drivers.' -Source 'registry'
        }

        'windbg-dbgeng' {
            if (-not $isWindowsHost) {
                return New-LabPrerequisiteResult -Component $Component -Status 'NotApplicable' -Detected 'non-Windows host' `
                    -Detail 'WinDbg is Windows-only.' -Remediation 'Install on Windows if testing PrivEditor.dll.' -Source 'command'
            }
            $windbg = Get-Command -Name windbgx -ErrorAction SilentlyContinue
            if ($windbg) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $windbg.Source `
                    -Detail 'WinDbg (windbgx) is available.' -Source 'command'
            }
            $dbgeng = 'C:\Program Files (x86)\Windows Kits\10\Debuggers\x64\dbgeng.dll'
            if (Test-Path -LiteralPath $dbgeng) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $dbgeng `
                    -Detail 'DbgEng is available under the Windows SDK debuggers.' -Source 'filesystem'
            }
            return New-LabPrerequisiteResult -Component $Component -Status 'OptionalMissing' -Detected 'windbgx/dbgeng not found' `
                -Detail 'WinDbg/DbgEng is not installed; PrivEditor.dll is a dbgeng extension and needs it for testing.' `
                -Remediation 'Install WinDbg (Store) or Windows SDK debugging tools.' -Source 'command+filesystem'
        }

        'powershell-7' {
            $pwsh = Get-Command -Name pwsh -ErrorAction SilentlyContinue
            if ($pwsh) {
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $pwsh.Source `
                    -Detail 'PowerShell 7 (pwsh) is available.' -Source 'command'
            }
            return New-LabPrerequisiteResult -Component $Component -Status 'OptionalMissing' -Detected 'pwsh not found' `
                -Detail 'PowerShell 7 is optional; Windows PowerShell 5.1 satisfies the required shell component.' `
                -Remediation 'Install PowerShell 7 with winget or the official MSI if you want pwsh.' -Source 'command'
        }

        'git' {
            $git = Get-Command -Name git -ErrorAction SilentlyContinue
            if ($git) {
                $version = ''
                try { $version = ((& git --version 2>$null) -join ' ').Trim() } catch { }
                return New-LabPrerequisiteResult -Component $Component -Status 'OK' -Detected $version -Detail 'Git is on PATH.' -Source 'command'
            }
            return New-LabPrerequisiteResult -Component $Component -Status 'OptionalMissing' -Detected 'git not found' `
                -Detail 'Git is optional; bundled artifacts do not require it.' `
                -Remediation 'Install Git for Windows if you need source updates.' -Source 'command'
        }

        default {
            return New-LabPrerequisiteResult -Component $Component -Status 'Unknown' -Detected 'no detector' `
                -Detail 'No detection handler is registered for this component id.' `
                -Remediation 'Add a handler in LabPrerequisite.ps1 or remove/update the manifest component.' `
                -Source 'none'
        }
    }
}

# ---------------------------------------------------------------------------
# Optional build probe (temporary, non-destructive to the repo)
# ---------------------------------------------------------------------------

function Invoke-LabBuildProbe {
    [CmdletBinding()]
    param(
        [string]$WorkDir,
        [switch]$RequireOsTargetingPack,
        [string]$Configuration = 'Release'
    )

    if (-not $WorkDir) {
        $WorkDir = Join-Path $env:TEMP ('labkit-probe-' + [Guid]::NewGuid().ToString('N'))
    }
    if (-not (Test-Path -LiteralPath $WorkDir)) {
        New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
    }

    $csproj = @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net472</TargetFramework>
    <EnableDefaultCompileItems>false</EnableDefaultCompileItems>
    <AutomaticallyUseReferenceAssemblyPackages>__AUTO_PACK__</AutomaticallyUseReferenceAssemblyPackages>
  </PropertyGroup>
  <ItemGroup>
    <Compile Include="Program.cs" />
  </ItemGroup>
</Project>
'@
    if ($RequireOsTargetingPack) {
        $csproj = $csproj.Replace('__AUTO_PACK__', 'false')
    }
    else {
        $csproj = $csproj.Replace('__AUTO_PACK__', 'true')
    }
    Set-Content -LiteralPath (Join-Path $WorkDir 'probe.csproj') -Value $csproj -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $WorkDir 'Program.cs') -Value 'class P { static void Main() { } }' -Encoding UTF8

    $originalVersion = $env:version
    if ($originalVersion -eq 'N/A') { $env:version = '1.0.0' }

    $output = @()
    $exitCode = 1
    try {
        $output = @(& dotnet build (Join-Path $WorkDir 'probe.csproj') -c $Configuration --nologo 2>&1)
        $exitCode = $LASTEXITCODE
    }
    catch {
        $output = @($_.Exception.Message)
        $exitCode = 1
    }
    finally {
        if ($null -ne $originalVersion) { $env:version = $originalVersion }
        else { Remove-Item -LiteralPath 'env:version' -ErrorAction SilentlyContinue }
    }

    $success = ($exitCode -eq 0)
    return [pscustomobject]@{
        Success        = $success
        ExitCode       = $exitCode
        WorkDir        = $WorkDir
        RequireOsTargetingPack = [bool]$RequireOsTargetingPack
        Output         = ($output -join "`n")
    }
}

# ---------------------------------------------------------------------------
# Reporting
# ---------------------------------------------------------------------------

function Get-LabPrerequisiteSummary {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object[]]$Results)

    $required = @($Results | Where-Object { $_.Required })
    $optional = @($Results | Where-Object { -not $_.Required })
    $blocking = @($required | Where-Object { $_.Status -in @('Missing', 'Outdated', 'Unknown') })
    return [pscustomobject]@{
        Total              = @($Results).Count
        Required           = $required.Count
        Optional           = $optional.Count
        BlockingRequired   = $blocking.Count
        Ok                 = @($Results | Where-Object { $_.Status -eq 'OK' }).Count
        PresentViaAlternative = @($Results | Where-Object { $_.Status -eq 'PresentViaAlternative' }).Count
        OptionalMissing    = @($Results | Where-Object { $_.Status -eq 'OptionalMissing' }).Count
        NotApplicable      = @($Results | Where-Object { $_.Status -eq 'NotApplicable' }).Count
        Unknown            = @($Results | Where-Object { $_.Status -eq 'Unknown' }).Count
        Blocking           = @($blocking | ForEach-Object { $_.Id })
    }
}

function Format-LabPrerequisiteTable {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object[]]$Results)

    $rows = @($Results | ForEach-Object {
        [pscustomobject]@{
            Component = $_.Name
            ID        = $_.Id
            Req       = if ($_.Required) { 'required' } else { 'optional' }
            Status    = $_.Status
            Version   = if ($_.Version) { $_.Version } else { '-' }
            Detail    = $_.Detail
        }
    })
    return ($rows | Format-Table Component, ID, Req, Status, Version, Detail -AutoSize -Wrap | Out-String)
}

function Write-LabPrerequisiteReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Results,
        [string]$Out,
        [switch]$Json
    )

    $summary = Get-LabPrerequisiteSummary -Results $Results
    $payload = [pscustomobject]@{
        GeneratedUtc = (Get-Date).ToUniversalTime().ToString('o')
        Summary      = $summary
        Components   = $Results
    }

    if (-not $Out -and -not $Json) {
        Write-Host ("Required: {0}; Optional: {1}; Blocking: {2}" -f $summary.Required, $summary.Optional, $summary.BlockingRequired) -ForegroundColor Cyan
        if ($summary.BlockingRequired -gt 0) {
            Write-Host ("Blocking required: {0}" -f ($summary.Blocking -join ', ')) -ForegroundColor Red
        }
        if ($summary.OptionalMissing -gt 0) {
            Write-Host ("Optional missing: {0}" -f (($Results | Where-Object { $_.Status -eq 'OptionalMissing' } | ForEach-Object { $_.Id }) -join ', ')) -ForegroundColor Yellow
        }
        if ($summary.NotApplicable -gt 0) {
            Write-Host ("Not applicable (platform): {0}" -f (($Results | Where-Object { $_.Status -eq 'NotApplicable' } | ForEach-Object { $_.Id }) -join ', ')) -ForegroundColor DarkGray
        }
        if ($summary.Unknown -gt 0) {
            Write-Host ("Unknown (need probe): {0}" -f (($Results | Where-Object { $_.Status -eq 'Unknown' } | ForEach-Object { $_.Id }) -join ', ')) -ForegroundColor DarkCyan
        }
        Write-Host ''
        foreach ($r in $Results) {
            $version = if ($r.Version) { [string]$r.Version } else { '' }
            $detail = if ($r.Detail) { $r.Detail } else { '' }
            Write-Host ("{0,-48} {1,-18} {2,-14} {3}" -f $r.Name, $r.Status, $version, $detail)
        }
        return $null
    }

    if ($Json -and $Out) {
        $payload | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $Out -Encoding UTF8
        return $payload
    }
    if ($Json) {
        return $payload | ConvertTo-Json -Depth 10
    }

    if ($Out) {
        $lines = @()
        $lines += '# Prerequisite check'
        $lines += ''
        $lines += '- Generated (UTC): ' + (Get-Date).ToUniversalTime().ToString('u')
        $lines += '- Required: ' + $summary.Required + '; blocking: ' + $summary.BlockingRequired
        $lines += '- Optional missing: ' + $summary.OptionalMissing + '; not applicable: ' + $summary.NotApplicable
        $lines += ''
        $lines += '| Component | Status | Version | Detail |'
        $lines += '| --- | --- | --- | --- |'
        foreach ($r in $Results) {
            $detail = ($r.Detail -replace '\|', '\|')
            $version = if ($r.Version) { [string]$r.Version } else { '' }
            $lines += ('| {0} | {1} | {2} | {3} |' -f $r.Name, $r.Status, $version, $detail)
        }
        Set-Content -LiteralPath $Out -Value ($lines -join "`n") -Encoding UTF8
    }
    return $payload
}