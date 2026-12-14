<#
.SYNOPSIS
    Fixed lab helper to enable the local Administrator account.

.DESCRIPTION
    The upstream EnableLocalAdmin.ps1 hardcodes Asa31904#! and always restarts.
    This version accepts a password (or prompts), supports -NoRestart, and only
    prints the password when -ShowPassword is supplied.

.NOTES
    Requires local Administrator. Lab-only.
#>
[CmdletBinding()]
param(
    [securestring]$Password,
    [switch]$NoRestart,
    [switch]$ShowPassword
)

$ErrorActionPreference = 'Stop'
if (-not $Password) {
    $Password = Read-Host -AsSecureString -Prompt 'New local Administrator password'
}

Enable-LocalUser -Name 'Administrator'
Set-LocalUser -Name 'Administrator' -Password $Password

Write-Host '[+] Local Administrator enabled and password set.'
if ($ShowPassword) {
    $plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password)
    )
    Write-Host '[+] Username: Administrator'
    Write-Host "[+] Password: $plain"
} else {
    Write-Host '[+] Password is not displayed. Use -ShowPassword to display it.'
}

if (-not $NoRestart) {
    Write-Host '[!] Restarting in 20 seconds (use -NoRestart to skip).'
    Start-Sleep -Seconds 20
    Restart-Computer -Force
}