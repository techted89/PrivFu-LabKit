# Cookbook

Integration copy of the Windows Local Privilege Escalation Cookbook for
PrivFu-LabKit. The original repo remains at
`/root/privTokenCompile/Windows-Local-Privilege-Escalation-Cookbook`.

## Contents

- `Notes/` — 15 upstream technique notes.
- `Scripts/` — 17 lab setup scripts.
- `Source/` — 17 source files.
- `Binaries/` — 7 lab binaries plus checksums, including `NCV_ADM64.exe` and a
  byte-identical compatibility copy `NCV_AMD64.exe`.
- `Pictures/` — 164 images.
- `Added-Notes/` — DllHijacking and StoredCredentialsWinlogon notes.
- `Build/` — generated .csproj/.sln files and `Build-Cookbook.ps1`.
- `fixed/` — patched copies for known hardcoded/broken resources.
- `Extra/PrivescEnum.ps1` — read-only enumeration helper.

## Techniques

- [AlwaysInstallElevated](/Notes/AlwaysInstallElevated.md)
- [AnswerFiles](/Notes/AnswerFiles.md)
- [LeakedCredentialsGitHubRepository](/Notes/LeakedCredentialsGitHubRepository.md)
- [LeakedCredentialsHardcodedCredentials](/Notes/LeakedCredentialsHardcodedCredentials.md)
- [LeakedCredentialsPowerShellHistory](/Notes/LeakedCredentialsPowerShellHistory.md)
- [LogonAutostartExecutionRegistryRunKeys](/Notes/LogonAutostartExecutionRegistryRunKeys.md)
- [LogonAutostartExecutionStartupFolder](/Notes/LogonAutostartExecutionStartupFolder.md)
- [SeBackupPrivilege](/Notes/SeBackupPrivilege.md)
- [SeImpersonatePrivilege](/Notes/SeImpersonatePrivilege.md)
- [StoredCredentialsRunas](/Notes/StoredCredentialsRunas.md)
- [UACBypass](/Notes/UACBypass.md)
- [UnquotedServicePath](/Notes/UnquotedServicePath.md)
- [WeakRegistryPermissions](/Notes/WeakRegistryPermissions.md)
- [WeakServiceBinaryPermissions](/Notes/WeakServiceBinaryPermissions.md)
- [WeakServicePermissions](/Notes/WeakServicePermissions.md)

Additional integration entries: `StoredCredentialsWinlogon` (script-only) and
`DllHijacking` (image-only, incomplete).

## Generated Artifacts

- `cookbook-playbooks.json` / `.md` — techniques, scripts, prerequisites, issues.
- `cookbook-resources.json` / `.md` — files, links, binaries, scripts, images.
- `cookbook-runbook.ps1` — generated dry-run runbook.
- `Cookbook-Report.md` — verification/issue report.

## Safety

Cookbook setup scripts can install services, modify the registry, create
accounts, or restart the host. Run only in an authorized lab. Review before
execution; prefer fixed scripts and avoid restart-sensitive scripts unless
intentionally preparing a VM.