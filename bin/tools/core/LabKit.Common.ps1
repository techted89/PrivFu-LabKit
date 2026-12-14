<# 
.SYNOPSIS
    Shared LabKit context, precondition, ACL, and service/registry helpers.

.DESCRIPTION
    Single source of truth for host discovery and read-only checks used by the
    orchestrator, fixed scripts, and cookbook automation. Components should call
    these helpers instead of reimplementing elevation, privilege, ACL, service,
    registry, or tool-discovery logic.

.NOTES
    Read-only by design. Test-* functions do not change system state.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-SharedHostContext {
    [CmdletBinding()]
    param()

    if (-not $IsWindows) {
        return [PSCustomObject]@{
            Hostname        = $env:COMPUTERNAME
            Username        = "$env:USERDOMAIN\$env:USERNAME"
            IsElevated      = $false
            IsAdminGroup    = $false
            OSVersion       = [Environment]::OSVersion.Version.ToString()
            OSCaption       = $null
            BuildNumber     = $null
            PSVersion       = $PSVersionTable.PSVersion.ToString()
            Privileges      = @{}
            DotNet4Release  = 0
            SessionId       = [int](Get-Process -Id $PID).SessionId
            Platform        = 'Unix'
            TimestampUtc    = (Get-Date).ToUniversalTime().ToString('o')
        }
    }

    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    $privileges = @{}
    $raw = & whoami /priv /fo csv 2>$null | ConvertFrom-Csv
    foreach ($row in @($raw)) {
        if ($null -eq $row) { continue }
        $name = $row.'Privilege Name'
        $state = $row.State
        if ($name) { $privileges[$name] = $state }
    }

    $netRelease = 0
    try {
        $netRelease = [int](Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction Stop).Release
    }
    catch { $netRelease = 0 }

    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue

    [PSCustomObject]@{
        Hostname        = $env:COMPUTERNAME
        Username        = $identity.Name
        IsElevated      = [bool]$isAdmin
        IsAdminGroup    = [bool]$isAdmin
        OSVersion       = if ($os) { $os.Version } else { [Environment]::OSVersion.Version.ToString() }
        OSCaption       = if ($os) { $os.Caption } else { $null }
        BuildNumber     = if ($os) { $os.BuildNumber } else { $null }
        PSVersion       = $PSVersionTable.PSVersion.ToString()
        Privileges      = $privileges
        DotNet4Release  = $netRelease
        SessionId       = [int](Get-Process -Id $PID).SessionId
        TimestampUtc    = (Get-Date).ToUniversalTime().ToString('o')
    }
}

function Test-CurrentUserElevated {
    [CmdletBinding()]
    param()
    if (-not $IsWindows) { return $false }
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-TokenPrivilege {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [psobject]$Context
    )
    if (-not $Context) { $Context = Get-SharedHostContext }
    if (-not $Context.Privileges.ContainsKey($Name)) { return $false }
    return ($Context.Privileges[$Name] -eq 'Enabled')
}

function Test-DotNetRuntime {
    [CmdletBinding()]
    param(
        [int]$MinRelease = 528040,
        [psobject]$Context
    )
    if (-not $Context) { $Context = Get-SharedHostContext }
    return ($Context.DotNet4Release -ge $MinRelease)
}

function Get-RegistryPolicyState {
    [CmdletBinding()]
    param()
    $result = @{}
    $queries = @(
        @{ Name='AlwaysInstallElevated'; Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\Installer' },
        @{ Name='EnableLUA'; Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' },
        @{ Name='DisableAntiSpyware'; Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender' },
        @{ Name='DisableAntiVirus'; Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender' }
    )
    foreach ($q in $queries) {
        try { $result[$q.Name] = (Get-ItemProperty -LiteralPath $q.Path -Name $q.Name -ErrorAction Stop).($q.Name) }
        catch { $result[$q.Name] = $null }
    }
    return $result
}

function Test-PathWritable {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$Identity = "$env:USERDOMAIN\$env:USERNAME"
    )
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    if (-not $IsWindows) { return $false }
    try {
        $acl = Get-Acl -LiteralPath $Path
        $me = (New-Object Security.Principal.NTAccount($Identity)).Translate([Security.Principal.SecurityIdentifier])
        foreach ($ace in $acl.Access) {
            if ($ace.AccessControlType -ne 'Allow') { continue }
            $rights = $ace.FileSystemRights.ToString()
            if ($rights -notmatch 'Write|Modify|FullControl|CreateFiles|CreateDirectories') { continue }
            try { $sid = $ace.IdentityReference.Translate([Security.Principal.SecurityIdentifier]) }
            catch { continue }
            if ($sid -eq $me) { return $true }
            $sidValue = $sid.Value
            if ($sidValue -in @('S-1-5-32-545', 'S-1-5-11', 'S-1-1-0')) { return $true } # Users, Authenticated Users, Everyone
        }
    }
    catch {
        # Access denied or other error — treat as not writable
        return $false
    }
    return $false
}

function Get-ServiceImagePaths {
    [CmdletBinding()]
    param()
    Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | ForEach-Object {
        $path = $_.PathName
        if (-not $path) { return }
        $unquoted = $false
        $exe = $null
        if ($path -match '^"?([^"]+?\.exe)') {
            $exe = $Matches[1]
            $unquoted = ($path -notmatch '^"' -and $path -match ' ')
        }
        [PSCustomObject]@{
            Name = $_.Name
            DisplayName = $_.DisplayName
            State = $_.State
            StartMode = $_.StartMode
            PathName = $path
            Exe = $exe
            Unquoted = $unquoted
            Parent = if ($exe) { Split-Path -Parent $exe } else { $null }
            ParentWritable = if ($exe) { Test-PathWritable (Split-Path -Parent $exe) } else { $false }
        }
    }
}

function Test-UnquotedServicePath {
    [CmdletBinding()]
    param()
    @(Get-ServiceImagePaths | Where-Object { $_.Unquoted -and $_.Parent -and -not $_.Parent.StartsWith($env:SystemRoot) })
}

function Test-ServiceAcl {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$Principal = 'BUILTIN\Users',
        [string]$Rights = 'WP,DC,WD,WO,DT,GA,AS,CR,LO'
    )
    # Service DACL via sc.exe sdshow. This is intentionally read-only.
    $sddl = (& sc.exe sdshow $Name 2>$null) -join ' '
    if (-not $sddl) { return $false }
    $d = ($sddl -split 'D:', 2 | Select-Object -Last 1)
    if (-not $d) { return $false }
    $entries = $d -split '(?=\()'
    foreach ($entry in $entries) {
        if ($entry -notmatch '\((?<ace>.*?)\)') { continue }
        $ace = $Matches['ace']
        if ($ace -notmatch '(?<sid>[^;]*);(?<rights>[^;]*);') { continue }
        $sid = $Matches['sid']
        $rightsStr = $Matches['rights']
        $isPrincipal = $false
        try {
            $sidObj = New-Object Security.Principal.SecurityIdentifier($sid)
            $names = $sidObj.Translate([Security.Principal.NTAccount]).Value -split ';'
            if ($names -contains $Principal -or $names -contains 'Everyone' -or $names -contains 'BUILTIN\Users') { $isPrincipal = $true }
        }
        catch { }
        if (-not $isPrincipal) { continue }
        foreach ($r in $Rights.Split(',')) {
            if ($rightsStr -match "(?<![A-Z])$r(?![A-Z])") { return $true }
        }
    }
    return $false
}

function Test-ToolAvailable {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)
    return [bool](Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

function Write-LabLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Message,
        [string]$LogDir = (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'automation/logs')
    )
    if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
    $line = '{0} {1}' -f (Get-Date).ToString('s'), $Message
    Add-Content -LiteralPath (Join-Path $LogDir ('labkit-{0}.log' -f (Get-Date -Format 'yyyyMMdd'))) -Value $line -Encoding UTF8
}

function Assert-LabElevated {
    [CmdletBinding()]
    param([switch]$AllowNonElevated)
    if (-not (Test-CurrentUserElevated)) {
        if ($AllowNonElevated) { return $false }
        throw 'LabKit operation requires an elevated PowerShell session. Re-run as Administrator or use -AllowNonElevated for read-only checks.'
    }
    return $true
}

