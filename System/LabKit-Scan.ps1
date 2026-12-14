<#
.SYNOPSIS
    LabKit host/target scanner (read-only).

.DESCRIPTION
    Collects host context and read-only local privilege-escalation findings:
    host/OS/privilege context, AlwaysInstallElevated, unquoted services,
    writable service binaries/directories, autorun targets, Winlogon auto-logon,
    stored credentials, PowerShell history secrets, unattend/answer files, and
    writable PATH directories. It also inventories available security/LPE tools.

    This scanner does not exploit, install, or change system state. It writes
    JSON/CSV/Markdown reports to -OutDir.

.PARAMETER OutDir
    Output directory. Default: LabKit/automation/scans/<timestamp>.

.PARAMETER ComputerName
    Optional remote computer (requires WinRM/PSRemoting and read-only access).
    When omitted, scans the local machine.

.PARAMETER NoTools
    Skip tool inventory.

.EXAMPLE
    .\LabKit-Scan.ps1

.EXAMPLE
    .\LabKit-Scan.ps1 -OutDir .\scans\lab01 -NoTools
#>
[CmdletBinding()]
param(
    [string]$OutDir = '',
    [string]$ComputerName = '',
    [switch]$NoTools
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not $IsWindows) {
    Write-Host "LabKit-Scan: non-Windows host detected; Windows-specific checks skipped." -ForegroundColor Yellow
    # Still produce a minimal report
    $script:Findings = New-Object System.Collections.ArrayList
    $script:Tools = New-Object System.Collections.ArrayList
    # ... fall through to report generation
}

function Add-Finding {
    param([string]$Vector, [string]$Detail, [string]$Severity = 'High', [string]$Technique = '')
    [void]$script:Findings.Add([pscustomobject]@{
        Vector = $Vector
        Severity = $Severity
        Detail = $Detail
        Technique = $Technique
    })
    Write-Host "[$Severity] $Vector : $Detail" -ForegroundColor Yellow
}

function Test-WritablePath {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $acl = Get-Acl -LiteralPath $Path
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        foreach ($ace in $acl.Access) {
            if ($ace.AccessControlType -ne 'Allow') { continue }
            $rights = $ace.FileSystemRights.ToString()
            if ($rights -notmatch 'Write|Modify|FullControl|CreateFiles') { continue }
            try { $sid = $ace.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value }
            catch { $sid = $ace.IdentityReference.Value }
            if ($sid -eq $me -or $sid -in @('S-1-5-32-545', 'S-1-5-11', 'S-1-1-0')) { return $true }
        }
    }
    catch { }
    return $false
}

function Get-LocalFindings {
    # Host / privilege context
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue

    # AlwaysInstallElevated
    $hklm = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Installer' -Name AlwaysInstallElevated -ErrorAction SilentlyContinue).AlwaysInstallElevated
    $hkcu = (Get-ItemProperty 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Installer' -Name AlwaysInstallElevated -ErrorAction SilentlyContinue).AlwaysInstallElevated
    if ($hklm -eq 1 -and $hkcu -eq 1) {
        Add-Finding 'AlwaysInstallElevated' 'HKLM and HKCU are both 1; MSI installation may run elevated.' 'High' 'AlwaysInstallElevated'
    }

    # Unquoted service paths and writable service binaries
    Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | ForEach-Object {
        $path = $_.PathName
        if (-not $path) { return }
        if ($path -notmatch '^"' -and $path -match ' ' -and $path -notmatch '^[A-Za-z]:\\Windows') {
            Add-Finding 'UnquotedServicePath' "$($_.Name) : $path" 'High' 'UnquotedServicePath'
        }
        if ($path -match '^"?([A-Za-z]:\\[^"]+?\.exe)') {
            $exe = $Matches[1]
            if ($exe -notmatch '^[A-Za-z]:\\Windows' -and (Test-WritablePath (Split-Path -Parent $exe))) {
                Add-Finding 'WritableServiceBinary' "$($_.Name) : $exe" 'High' 'WeakServiceBinaryPermissions'
            }
        }
    }

    # Autorun targets
    'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' | ForEach-Object {
        $key = $_
        if (-not (Test-Path -LiteralPath $key)) { return }
        $props = Get-Item -LiteralPath $key
        foreach ($p in $props.Property) {
            $val = (Get-ItemProperty -LiteralPath $key -Name $p -ErrorAction SilentlyContinue).$p
            if ($val -match '([A-Za-z]:\\[^"]+?\.exe)') {
                $exe = $Matches[1]
                if (Test-WritablePath (Split-Path -Parent $exe)) {
                    Add-Finding 'WritableAutorun' "$key\$p : $exe" 'High' 'LogonAutostartExecution'
                }
            }
        }
    }

    # Startup folders
    $startupPaths = @(
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Startup'),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup')
    )
    foreach ($sp in $startupPaths) {
        if (Test-WritablePath $sp) { Add-Finding 'WritableStartupFolder' $sp 'High' 'LogonAutostartExecutionStartupFolder' }
    }

    # Winlogon auto-logon
    $wl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $wlProps = Get-ItemProperty -LiteralPath $wl -ErrorAction SilentlyContinue
    if ($wlProps.AutoAdminLogon -eq '1' -or $wlProps.DefaultPassword) {
        Add-Finding 'WinlogonAutoLogon' 'AutoAdminLogon or DefaultPassword is configured; credential exposure risk.' 'Medium' 'StoredCredentialsWinlogon'
    }

    # Credential Manager
    $cmdkey = & cmdkey /list 2>$null
    if ($cmdkey -and ($cmdkey -match 'Target:')) {
        Add-Finding 'CredentialManager' 'Stored credentials found via cmdkey /list.' 'Medium' 'StoredCredentialsRunas'
    }

    # PowerShell history
    $hist = Join-Path $env:APPDATA 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt'
    if (Test-Path -LiteralPath $hist) {
        $text = Get-Content -LiteralPath $hist -ErrorAction SilentlyContinue
        if ($text -match '(?i)pass(word|wd)?|secret|-p\s+\S+') {
            Add-Finding 'PowerShellHistory' 'Potential secrets in PSReadLine history.' 'Medium' 'LeakedCredentialsPowerShellHistory'
        }
    }

    # Unattend / answer files
    $unattendPaths = @(
        'C:\Windows\Panther\unattend.xml',
        'C:\Windows\Panther\Unattend\unattend.xml',
        'C:\Windows\System32\Sysprep\unattend.xml',
        'C:\Windows\System32\Sysprep\sysprep.xml',
        'C:\Windows\System32\Sysprep\Panther\unattend.xml',
        'C:\Windows\sysprep.inf',
        'C:\Windows\unattend.xml',
        'C:\unattend.xml',
        'C:\sysprep.inf'
    )
    foreach ($p in $unattendPaths) {
        if (Test-Path -LiteralPath $p) { Add-Finding 'UnattendedInstallFile' $p 'Medium' 'AnswerFiles' }
    }

    # Writable PATH directories
    foreach ($dir in ($env:PATH -split ';')) {
        if ($dir -and (Test-WritablePath $dir)) { Add-Finding 'WritablePATH' $dir 'Medium' 'WritablePATH' }
    }

    # Current token privileges of interest
    $priv = & whoami /priv 2>$null
    if ($priv) {
        foreach ($name in @('SeDebugPrivilege', 'SeBackupPrivilege', 'SeRestorePrivilege', 'SeImpersonatePrivilege', 'SeTcbPrivilege', 'SeTakeOwnershipPrivilege', 'SeSecurityPrivilege', 'SeCreateTokenPrivilege')) {
            if ($priv -match ("(?m)^\s*$name\s+Enabled")) {
                Add-Finding 'EnabledPrivilege' "$name is enabled in the current token." 'Medium' 'PrivFu/PrivilegedOperations'
            }
        }
    }

    # Tool inventory
    if (-not $NoTools) {
        $toolNames = @(
            'SharpUp.exe','PowerUp.ps1','BeRoot.exe','PrivescCheck.ps1','winPEAS.exe','winpeas.exe',
            'PrintSpoofer.exe','PrintSpoofer64.exe','Seatbelt.exe','accesschk.exe','accesschk64.exe',
            'nxc.exe','netexec.exe','impacket-secretsdump.py','evil-winrm.rb','csc.exe','msbuild.exe',
            'cobaltstrike','houdini','mimikatz.exe'
        )
        foreach ($t in $toolNames) {
            $cmd = Get-Command -Name $t -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($cmd) { [void]$script:Tools.Add([pscustomobject]@{ Tool = $t; Path = $cmd.Source; Available = $true }) }
            else { [void]$script:Tools.Add([pscustomobject]@{ Tool = $t; Path = ''; Available = $false }) }
        }
    }
}

function Get-RemoteFindings {
    param([string]$ComputerName)
    if (-not $ComputerName) { return }
    $scriptBlock = {
        $findings = @()
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        $hklm = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Installer' -Name AlwaysInstallElevated -ErrorAction SilentlyContinue).AlwaysInstallElevated
        $hkcu = (Get-ItemProperty 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Installer' -Name AlwaysInstallElevated -ErrorAction SilentlyContinue).AlwaysInstallElevated
        if ($hklm -eq 1 -and $hkcu -eq 1) { $findings += 'AlwaysInstallElevated' }
        Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.PathName -notmatch '^"' -and $_.PathName -match ' ' -and $_.PathName -notmatch '^[A-Za-z]:\\Windows') {
                $findings += "UnquotedServicePath: $($_.Name) : $($_.PathName)"
            }
        }
        $wl = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -ErrorAction SilentlyContinue
        if ($wl.AutoAdminLogon -eq '1' -or $wl.DefaultPassword) { $findings += 'WinlogonAutoLogon' }
        [pscustomobject]@{ ComputerName = $env:COMPUTERNAME; IsAdmin = $isAdmin; OS = $os.Caption; Findings = $findings }
    }
    try {
        $remote = Invoke-Command -ComputerName $ComputerName -ScriptBlock $scriptBlock -ErrorAction Stop
        Add-Finding 'RemoteScan' "$ComputerName : admin=$($remote.IsAdmin); os=$($remote.OS); findings=$($remote.Findings -join '; ')" 'Info'
    }
    catch {
        Add-Finding 'RemoteScan' "Remote scan failed for $ComputerName : $($_.Exception.Message)" 'Low'
    }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if (-not $OutDir) {
    $base = Split-Path -Parent $PSScriptRoot
    $OutDir = Join-Path (Join-Path $base 'automation/scans') (Get-Date -Format 'yyyyMMdd-HHmmss')
}
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path

$hostInfo = [pscustomobject]@{
    Timestamp = (Get-Date).ToString('o')
    ComputerName = if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { (hostname) }
    User = if ($env:USERDOMAIN -and $env:USERNAME) { "$env:USERDOMAIN\$env:USERNAME" } elseif ($env:USER) { $env:USER } else { (whoami) }
    IsAdmin = if ($IsWindows) { (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } else { $false }
    PSVersion = $PSVersionTable.PSVersion.ToString()
}

if ($IsWindows) {
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $hostInfo | Add-Member -NotePropertyName OS -NotePropertyValue $os.Caption -Force
        $hostInfo | Add-Member -NotePropertyName Build -NotePropertyValue $os.BuildNumber -Force
        $hostInfo | Add-Member -NotePropertyName Architecture -NotePropertyValue $os.OSArchitecture -Force
    }
    catch {
        $hostInfo | Add-Member -NotePropertyName OS -NotePropertyValue "Windows (WMI failed)" -Force
        $hostInfo | Add-Member -NotePropertyName Build -NotePropertyValue 0 -Force
        $hostInfo | Add-Member -NotePropertyName Architecture -NotePropertyValue "unknown" -Force
    }
}
else {
    $osCaption = "Linux/Unix"
    $arch = "unknown"
    try {
        $cim = Get-CimInstance CIM_OperatingSystem -ErrorAction SilentlyContinue
        if ($cim) { $osCaption = $cim.Caption; $arch = $cim.OSArchitecture }
    }
    catch { }
    if ($osCaption -eq "Linux/Unix" -and (Test-Path /etc/os-release)) {
        $osCaption = (Get-Content /etc/os-release | Where-Object { $_ -match '^PRETTY_NAME=' } | ForEach-Object { $_ -replace '^PRETTY_NAME="?', '' -replace '"?$', '' }) | Select-Object -First 1
    }
    $hostInfo | Add-Member -NotePropertyName OS -NotePropertyValue $osCaption -Force
    $hostInfo | Add-Member -NotePropertyName Build -NotePropertyValue 0 -Force
    $hostInfo | Add-Member -NotePropertyName Architecture -NotePropertyValue $arch -Force
}

if ($ComputerName) { Get-RemoteFindings -ComputerName $ComputerName }
else {
    if ($IsWindows) { Get-LocalFindings }
    else { Write-Host "Local Windows checks skipped on non-Windows host." -ForegroundColor DarkGray }
}

$report = [pscustomobject]@{
    Host = $hostInfo
    Findings = @($script:Findings)
    Tools = @($script:Tools)
    Generated = (Get-Date).ToString('o')
}

Set-Content -LiteralPath (Join-Path $OutDir 'scan.json') -Value (ConvertTo-Json -InputObject $report -Depth 12) -Encoding UTF8
$report.Findings | Export-Csv -LiteralPath (Join-Path $OutDir 'findings.csv') -NoTypeInformation -Encoding UTF8

$md = New-Object System.Collections.ArrayList
[void]$md.Add('# LabKit Scan Report')
[void]$md.Add('')
[void]$md.Add("- Computer: $($hostInfo.ComputerName)")
[void]$md.Add("- User: $($hostInfo.User)")
[void]$md.Add("- Admin: $($hostInfo.IsAdmin)")
[void]$md.Add("- OS: $($hostInfo.OS) (build $($hostInfo.Build), $($hostInfo.Architecture))")
[void]$md.Add("- PowerShell: $($hostInfo.PSVersion)")
[void]$md.Add("- Findings: $($script:Findings.Count)")
[void]$md.Add('')
[void]$md.Add('| Severity | Vector | Detail | Technique |')
[void]$md.Add('|---|---|---|---|')
foreach ($f in $script:Findings) {
    [void]$md.Add("| $($f.Severity) | $($f.Vector) | $($f.Detail) | $($f.Technique) |")
}
[void]$md.Add('')
[void]$md.Add('## Tool inventory')
[void]$md.Add('')
[void]$md.Add('| Tool | Available | Path |')
[void]$md.Add('|---|---|---|')
foreach ($t in $script:Tools) {
    [void]$md.Add("| $($t.Tool) | $($t.Available) | $($t.Path) |")
}
Set-Content -LiteralPath (Join-Path $OutDir 'scan.md') -Value ($md -join "`n") -Encoding UTF8

Write-Host ''
Write-Host "Scan complete: $($script:Findings.Count) finding(s). Reports: $OutDir" -ForegroundColor Green
if ($script:Findings.Count -gt 0) {
    Write-Host 'Review scan.md; do not execute findings without authorization.' -ForegroundColor Yellow
}
exit 0