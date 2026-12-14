# Stored Credentials (Winlogon) — Added Integration Note

> **Status:** additional upstream script. `Lab-Setup-Scripts/StoredCredentialsWinlogon.ps1`
> exists but is not referenced by any README note or technique. This document
> records what the script does and how to use the fixed version.

## Description

The script configures Windows auto-logon via the Winlogon registry values:

- `DefaultUserName`
- `DefaultPassword`
- `DefaultDomainName`
- `AutoAdminLogon = 1`

When enabled, Windows can log in automatically with the stored credentials. The
upstream script hardcodes `Administrator` / `Asa31904#!`, uses `$env:USERDOMAIN`
as the domain, and restarts the computer after 10 seconds.

This is a credential-exposure / auto-logon weakness: anyone who can read the
registry (or who obtains the auto-logon session) gets the account credential. It
is lab-only.

## Lab setup

Upstream:

```powershell
.\StoredCredentialsWinlogon.ps1
```

Fixed (recommended):

```powershell
.\fixed\StoredCredentialsWinlogon.ps1 -NoRestart
```

The fixed version accepts `-UserName`, `-Password` (SecureString), `-Domain`, and
`-NoRestart`. If `-Password` is omitted it prompts with `Read-Host -AsSecureString`.

## Enumeration

```powershell
reg query HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon /v AutoAdminLogon
reg query HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon /v DefaultUserName
reg query HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon /v DefaultDomainName
reg query HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon /v DefaultPassword
```

If `AutoAdminLogon` is `1` and `DefaultPassword` is present, treat the credential
as exposed. Remove the values after testing.

## Exploitation / impact

- Use the stored account credential for RDP/WinRM/SMB if it is valid.
- Or use the automatic logon session to access the desktop as that account.
- The upstream script restarts the host; the fixed script can avoid that with
  `-NoRestart`.

## Mitigation

- Remove `AutoAdminLogon`, `DefaultPassword`, `DefaultUserName`, and
  `DefaultDomainName` when auto-logon is not required.
- Use LAPS / managed local accounts and privileged access workstations.
- Audit Winlogon auto-logon configuration and registry ACLs.
- Never store plaintext credentials in Winlogon on production systems.

## References

- `Lab-Setup-Scripts/StoredCredentialsWinlogon.ps1`
- `fixed/StoredCredentialsWinlogon.ps1`
- Microsoft Winlogon / autologon documentation (search "AutoAdminLogon")

## Integration status

`Cookbook-Automation.ps1` lists this as `stored-credentials-winlogon` with
`documented = false` and points to the fixed script. Add it to the lab inventory
or remove it if it is not part of the intended scenario set.