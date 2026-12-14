<#
.SYNOPSIS
    Fixed lab setup for Stored Credentials (Runas).

.DESCRIPTION
    The upstream StoredCredentialsRunas.ps1 contains the placeholder token *** on
    the New-StoredCredential command, so it cannot run. This version prompts for
    (or receives) a SecureString and writes the credential to the Windows
    Credentials Manager with the CredentialManager module.

.NOTES
    Lab-only. Requires local Administrator and the CredentialManager module.
#>
[CmdletBinding()]
param(
    [string]$Target = 'WORKGROUP\Administrator',
    [string]$UserName = '',
    [securestring]$Password,
    [ValidateSet('LocalMachine', 'CurrentUser')]
    [string]$Persist = 'LocalMachine',
    [ValidateSet('DomainPassword', 'Generic')]
    [string]$Type = 'DomainPassword'
)

$ErrorActionPreference = 'Stop'
if (-not $UserName) { $UserName = $Target }

if (-not $Password) {
    $Password = Read-Host -AsSecureString -Prompt "Password for $UserName"
}

if (-not (Get-Module -ListAvailable -Name CredentialManager)) {
    Install-Module -Name CredentialManager -Force
}
Import-Module CredentialManager

Write-Host "[+] Saving credential '$Target' for '$UserName' ($Persist/$Type)"
New-StoredCredential -Target $Target -UserName $UserName -Password $Password -Persist $Persist -Type $Type

Write-Host "[+] Done. Verify with: cmdkey /list"