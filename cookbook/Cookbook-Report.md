# Windows Local Privilege Escalation Cookbook — Integration Report

- Source: https://github.com/nickvourd/Windows-Local-Privilege-Escalation-Cookbook
- Techniques: 17 (15 documented, 2 additional/image-only)
- Setup scripts referenced by techniques: 14
- Binary assets: 8; image assets: 164
- Issues: 11 total, 9 High/Medium

## Technique summary

| ID | Name | Category | Severity | Documented | Setup script |
|---|---|---|---|---|---|
| always-install-elevated | AlwaysInstallElevated | Configuration / Windows Installer | High | True | Lab-Setup-Scripts/AlwaysInstallElevated.ps1 |
| answer-files | Answer files (Unattend files) | Credential / Unattended installation | High | True | Lab-Setup-Scripts/AnswerFiles.ps1 |
| logon-autostart-registry-run-keys | Logon Autostart Execution (Registry Run Keys) | Persistence / Autostart | High | True | Lab-Setup-Scripts/LogonAutostartExecutionRegistryRunKeys.ps1 |
| logon-autostart-startup-folder | Logon Autostart Execution (Startup Folder) | Persistence / Autostart | High | True | Lab-Setup-Scripts/LogonAutostartExecutionStartupFolder.ps1 |
| leaked-credentials-github | Leaked Credentials (GitHub Repository) | Credential / Source control | High | True |  |
| leaked-credentials-hardcoded | Leaked Credentials (Hardcoded Credentials) | Credential / Application source | High | True | Lab-Setup-Scripts/HardcodedCredentialsDotNetApp.ps1 |
| leaked-credentials-powershell-history | Leaked Credentials (PowerShell History) | Credential / Command history | High | True |  |
| sebackup-privilege | SeBackupPrivilege | Privilege / Backup | High | True | Lab-Setup-Scripts/SeBackupPrivilege.ps1 |
| seimpersonate-privilege | SeImpersonatePrivilege | Privilege / Impersonation | High | True | Lab-Setup-Scripts/SeImpersonatePrivilege.ps1 |
| stored-credentials-runas | Stored Credentials (Runas) | Credential / Credential Manager | High | True | Lab-Setup-Scripts/StoredCredentialsRunas.ps1 |
| uac-bypass | UAC Bypass | UAC / Bypass | High | True | Lab-Setup-Scripts/EnableUAC.ps1 |
| unquoted-service-path | Unquoted Service Path | Service / Path | High | True | Lab-Setup-Scripts/UnquotedServicePath.ps1 |
| weak-service-binary-permissions | Weak Service Binary Permissions | Service / Binary ACL | High | True | Lab-Setup-Scripts/WeakServiceBinaryPermissions.ps1 |
| weak-service-permissions | Weak Service Permissions | Service / DACL | High | True | Lab-Setup-Scripts/WeakServicePermissions.ps1 |
| weak-registry-permissions | Weak Registry Permissions | Service / Registry ACL | High | True | Lab-Setup-Scripts/WeakRegistryPermissions.ps1 |
| stored-credentials-winlogon | Stored Credentials (Winlogon) [additional script] | Credential / AutoLogon | High | False | Lab-Setup-Scripts/StoredCredentialsWinlogon.ps1 |
| dll-hijacking | DLL Hijacking [image-only / incomplete] | Persistence / DLL hijacking | High | False |  |

## Issues / missing resources

| ID | Severity | File | Detail | Fix |
|---|---|---|---|---|
| storedcredentialsrunas-hardcoded | Medium | Lab-Setup-Scripts/StoredCredentialsRunas.ps1 | The script hardcodes the stored-credential password instead of prompting for it. | Use fixed/StoredCredentialsRunas.ps1, which accepts/prompts for a SecureString. |
| unquoted-service-path-mkdir | High | Lab-Setup-Scripts/UnquotedServicePath.ps1 | The first-run mkdir command is unquoted and can create unintended paths. | Use fixed/UnquotedServicePath.ps1, which uses New-Item -Path $folderPath -ItemType Directory -Force. |
| hardcoded-Lab-Setup-Scripts-EnableLocalAdmin-ps1 | Medium | Lab-Setup-Scripts/EnableLocalAdmin.ps1 | Hardcoded Administrator password | Use a lab-only override or fixed/EnableLocalAdmin.ps1 / fixed/StoredCredentialsWinlogon.ps1; never reuse outside the lab. |
| hardcoded-Lab-Setup-Scripts-StoredCredentialsWinlogon-ps1 | Medium | Lab-Setup-Scripts/StoredCredentialsWinlogon.ps1 | Hardcoded Administrator/auto-logon password | Use a lab-only override or fixed/EnableLocalAdmin.ps1 / fixed/StoredCredentialsWinlogon.ps1; never reuse outside the lab. |
| hardcoded-Lab-Setup-Source-Code-CustomDotNetApp-cs | Medium | Lab-Setup-Source-Code/CustomDotNetApp.cs | Hardcoded application credential | Use a lab-only override or fixed/EnableLocalAdmin.ps1 / fixed/StoredCredentialsWinlogon.ps1; never reuse outside the lab. |
| hardcoded-Lab-Setup-Source-Code-CustomJavaApp-java | Medium | Lab-Setup-Source-Code/CustomJavaApp.java | Hardcoded application credential | Use a lab-only override or fixed/EnableLocalAdmin.ps1 / fixed/StoredCredentialsWinlogon.ps1; never reuse outside the lab. |
| customdotnetapp-typo | Low | Lab-Setup-Source-Code/CustomDotNetApp.cs | The hardcoded username is misspelled "Adminstrator"; the compiled binary expects the same typo. | Correct both the variable and comparison if rebuilding; otherwise document the lab credential exactly. |
| customdotnetapp-installer-mismatch | Medium | Lab-Setup-Source-Code/ProjectInstaller.CustomDotNetApp.Designer.cs | The installer metadata uses Service5/.NET Custom Service, while the setup script installs Custom Dot Net Service / Custom .NET Service. | Use one identity consistently (New-Service or the installer) and document it. |
| missing-build-resources | Medium | Lab-Setup-Source-Code/ | The source tree has no .csproj/.sln, ProjectInstaller.cs, or service designer files, so the provided source cannot be rebuilt as-is. | Use Cookbook/Build (generated csproj/Program.cs/designer files) or rebuild in Visual Studio with the missing project items added. |
| unlinked-images | Low | Pictures/* | 37 image file(s) are not referenced by any note. | Link them to the relevant note or document them as assets; Dll-Hijacking images are a known example. |
| dll-hijacking-note-missing | Medium | Notes/DllHijacking.md | Dll-Hijacking screenshots exist but there is no note or lab setup script. | Create a note with commands, prerequisites, and verification, or remove the orphan images. |

## Checksums

- 21A208E615C77D2CA3B2C16C86851A0F: MISSING
- 1.exe       	AD78384BB3D30A47E32B7080D24B332C: MISSING
- 936D5F332168C263C1B43DCF24350438: MISSING
- 9883769C732076059739DC1F11B91155: MISSING
- 867A96D7C60FD18109B717E20A416531: MISSING
- 9E7CF367A5550FDCA2665D91064D6111: MISSING
- 63282D825FE2D8C451D7474704797144: MISSING

## Generated artifacts

- $playbookJson — technique metadata, setup/enumeration/exploitation commands, references
- $resourcesJson — file inventory, hashes, links, checksums, issues
- $runbook — safe PowerShell runbook (dry-run by default)
- `fixed/` — corrected copies of broken/hardcoded lab scripts

## Safety

These are lab-only Windows privilege-escalation techniques. Run only in a lab you own or are authorized to test. The generated runbook is dry-run by default; setup scripts that restart the host are skipped unless `-AllowRestart`, and exploitation commands require `-Exploit` in addition to `-Execute -Yes`.

