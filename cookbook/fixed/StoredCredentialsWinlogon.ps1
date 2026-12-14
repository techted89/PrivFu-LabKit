<#
.SYNOPSIS
    Fixed lab setup for stored auto-logon credentials (Winlogon).

.DESCRIPTION
    The upstream StoredCredentialsWinlogon.ps1 hardcodes Administrator/Asa31904#!
    and always restarts the computer. This version accepts parameters/prompts,
    supports -NoRestart, and keeps the same Winlogon AutoAdminLogon configuration.

    WARNING: AutoAdminLogon requires the password in plaintext in the registry.
    This is intentionally a lab-only weakness. Remove it after testing.

.NOTES
    Requires local Administrator.
#>
[CmdletBinding()]
param(
    [string]$UserName = 'Administrator',
    [securestring]$Password,
    [string]$Domain,
    [switch]$NoRestart
)

$ErrorActionPreference = 'Stop'
if (-not $Password) {
    $Password = Read-Host -AsSecureString -Prompt "Password for $UserName"
}
if (-not $Domain) { $Domain = $env:USERDOMAIN }

$plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
    [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password)
)

$RegistryPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
$Values = @('DefaultUserName', 'DefaultPassword', 'DefaultDomainName', 'AutoAdminLogon')

foreach ($Value in $Values) {
    if (-not (Test-Path -LiteralPath $RegistryPath)) {
        New-Item -Path $RegistryPath -Force | Out-Null
    }
}

Set-ItemProperty -Path $RegistryPath -Name 'DefaultUserName' -Value $UserName -Type String -Force
Set-ItemProperty -Path $RegistryPath -Name 'DefaultPassword' -Value $plain -Type String -Force
Set-ItemProperty -Path $RegistryPath -Name 'DefaultDomainName' -Value $Domain -Type String -Force
Set-ItemProperty -Path $RegistryPath -Name 'AutoAdminLogon' -Value '1' -Type String -Force

Write-Host "[+] AutoAdminLogon configured for $Domain\$UserName"
Write-Host "[+] Remove these values after testing: DefaultPassword, AutoAdminLogon"

if (-not $NoRestart) {
    Write-Host '[!] Restarting in 10 seconds (use -NoRestart to skip).'
    Start-Sleep -Seconds 10
    Restart-Computer -Force
}