<#
.SYNOPSIS
    Dependency-free Windows local privilege-escalation enumeration.

.DESCRIPTION
    Read-only checks for common misconfiguration vectors from the Cookbook:
    AlwaysInstallElevated, unquoted service paths, writable service binaries,
    writable autorun targets, Winlogon auto-logon, stored credentials, PowerShell
    history, unattend files, and writable PATH directories.

    This is discovery only. It does not exploit anything and does not require
    Administrator rights. Run it on a system you own or are authorized to test.

.EXAMPLE
    .\PrivescEnum.ps1

.EXAMPLE
    .\PrivescEnum.ps1 -OutputPath C:\Temp\privesc-enum.txt
#>
[CmdletBinding()]
param(
    [string]$OutputPath
)

$ErrorActionPreference = 'SilentlyContinue'
$findings = New-Object System.Collections.ArrayList

function Add-Finding {
    param([string]$Vector, [string]$Detail, [string]$Severity = 'High')
    [void]$findings.Add([pscustomobject]@{ Vector = $Vector; Severity = $Severity; Detail = $Detail })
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

Write-Host '=== Windows Local Privilege Escalation Enumeration ===' -ForegroundColor Cyan

# AlwaysInstallElevated
$hklm = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Installer' -Name AlwaysInstallElevated -ErrorAction SilentlyContinue).AlwaysInstallElevated
$hkcu = (Get-ItemProperty 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Installer' -Name AlwaysInstallElevated -ErrorAction SilentlyContinue).AlwaysInstallElevated
if ($hklm -eq 1 -and $hkcu -eq 1) {
    Add-Finding 'AlwaysInstallElevated' 'HKLM and HKCU are both 1; MSI installation may run elevated.'
}

# Unquoted service paths and writable service binaries
Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | ForEach-Object {
    $path = $_.PathName
    if (-not $path) { return }
    if ($path -notmatch '^"' -and $path -match ' ' -and $path -notmatch '^[A-Za-z]:\\Windows') {
        Add-Finding 'UnquotedServicePath' "$($_.Name) : $path"
    }
    if ($path -match '^"?([A-Za-z]:\\[^"]+?\.exe)') {
        $exe = $Matches[1]
        if ($exe -notmatch '^[A-Za-z]:\\Windows' -and (Test-WritablePath (Split-Path -Parent $exe))) {
            Add-Finding 'WritableServiceBinary' "$($_.Name) : $exe" 'High'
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
                Add-Finding 'WritableAutorun' "$key\$p : $exe"
            }
        }
    }
}

# Winlogon auto-logon
$wl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
$wlProps = Get-ItemProperty -LiteralPath $wl -ErrorAction SilentlyContinue
if ($wlProps.AutoAdminLogon -eq '1' -or $wlProps.DefaultPassword) {
    Add-Finding 'WinlogonAutoLogon' 'AutoAdminLogon or DefaultPassword is configured; credential exposure risk.' 'Medium'
}

# Credential Manager / stored credentials
$cmdkey = & cmdkey /list 2>$null
if ($cmdkey -and ($cmdkey -match 'Target:')) {
    Add-Finding 'CredentialManager' 'Stored credentials found via cmdkey /list.' 'Medium'
}

# PowerShell history
$hist = Join-Path $env:APPDATA 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt'
if (Test-Path -LiteralPath $hist) {
    $text = Get-Content -LiteralPath $hist -ErrorAction SilentlyContinue
    if ($text -match '(?i)pass(word|wd)?|secret|-p\s+\S+') {
        Add-Finding 'PowerShellHistory' 'Potential secrets in PSReadLine history.' 'Medium'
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
    if (Test-Path -LiteralPath $p) { Add-Finding 'UnattendedInstallFile' $p 'Medium' }
}

# Writable PATH directories
foreach ($dir in ($env:PATH -split ';')) {
    if ($dir -and (Test-WritablePath $dir)) {
        Add-Finding 'WritablePATH' $dir 'Medium'
    }
}

Write-Host "`nFindings: $($findings.Count)" -ForegroundColor Cyan
if ($OutputPath) {
    $findings | Export-Csv -LiteralPath $OutputPath -NoTypeInformation -Encoding UTF8
    Write-Host "Report -> $OutputPath"
}