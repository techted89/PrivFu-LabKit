# Cookbook Techniques

| ID | Name | Category | Severity | Documented | Setup script | Fixed script |
|---|---|---|---|---|---|---|
| always-install-elevated | AlwaysInstallElevated | Configuration / Windows Installer | High | True | Lab-Setup-Scripts/AlwaysInstallElevated.ps1 |  |
| answer-files | Answer files (Unattend files) | Credential / Unattended installation | High | True | Lab-Setup-Scripts/AnswerFiles.ps1 |  |
| logon-autostart-registry-run-keys | Logon Autostart Execution (Registry Run Keys) | Persistence / Autostart | High | True | Lab-Setup-Scripts/LogonAutostartExecutionRegistryRunKeys.ps1 |  |
| logon-autostart-startup-folder | Logon Autostart Execution (Startup Folder) | Persistence / Autostart | High | True | Lab-Setup-Scripts/LogonAutostartExecutionStartupFolder.ps1 |  |
| leaked-credentials-github | Leaked Credentials (GitHub Repository) | Credential / Source control | High | True |  |  |
| leaked-credentials-hardcoded | Leaked Credentials (Hardcoded Credentials) | Credential / Application source | High | True | Lab-Setup-Scripts/HardcodedCredentialsDotNetApp.ps1 |  |
| leaked-credentials-powershell-history | Leaked Credentials (PowerShell History) | Credential / Command history | High | True |  |  |
| sebackup-privilege | SeBackupPrivilege | Privilege / Backup | High | True | Lab-Setup-Scripts/SeBackupPrivilege.ps1 |  |
| seimpersonate-privilege | SeImpersonatePrivilege | Privilege / Impersonation | High | True | Lab-Setup-Scripts/SeImpersonatePrivilege.ps1 |  |
| stored-credentials-runas | Stored Credentials (Runas) | Credential / Credential Manager | High | True | Lab-Setup-Scripts/StoredCredentialsRunas.ps1 | fixed/StoredCredentialsRunas.ps1 |
| uac-bypass | UAC Bypass | UAC / Bypass | High | True | Lab-Setup-Scripts/EnableUAC.ps1 |  |
| unquoted-service-path | Unquoted Service Path | Service / Path | High | True | Lab-Setup-Scripts/UnquotedServicePath.ps1 | fixed/UnquotedServicePath.ps1 |
| weak-service-binary-permissions | Weak Service Binary Permissions | Service / Binary ACL | High | True | Lab-Setup-Scripts/WeakServiceBinaryPermissions.ps1 |  |
| weak-service-permissions | Weak Service Permissions | Service / DACL | High | True | Lab-Setup-Scripts/WeakServicePermissions.ps1 |  |
| weak-registry-permissions | Weak Registry Permissions | Service / Registry ACL | High | True | Lab-Setup-Scripts/WeakRegistryPermissions.ps1 |  |
| stored-credentials-winlogon | Stored Credentials (Winlogon) [additional script] | Credential / AutoLogon | High | False | Lab-Setup-Scripts/StoredCredentialsWinlogon.ps1 | fixed/StoredCredentialsWinlogon.ps1 |
| dll-hijacking | DLL Hijacking [image-only / incomplete] | Persistence / DLL hijacking | High | False |  |  |

## Issues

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
