#!/usr/bin/env python3
"""
Generate automation/component-registry.json for PrivFu-LabKit.

The registry is derived from:
  - automation/tools.json (PrivFu inventory: 44 exes + 3 native/driver entries)
  - cookbook/Notes, cookbook/Scripts, cookbook/Source, cookbook/Binaries,
    cookbook/Pictures, cookbook/Build, cookbook/fixed, cookbook/Extra
  - bin/tools/fixed (canonical patched setup scripts)

It enforces one component per unique (subsystem, intent, route) signature and
records deprecated/aliased originals instead of duplicating live actions.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
TOOLS = ROOT / "automation" / "tools.json"
OUT = ROOT / "automation" / "component-registry.json"


def slug(value: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", value.lower()).strip("-")


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def rel(path: Path) -> str:
    return path.relative_to(ROOT).as_posix()


def comp(**kwargs):
    base = {
        "id": "",
        "source": "LabKit",
        "subsystem": "Unclassified",
        "intent": "Unspecified",
        "route": "Unspecified",
        "description": "",
        "preconditions": [],
        "handlerType": "ReferenceOnly",
        "entryPoint": "",
        "artifactPath": "",
        "state": "ReferenceOnly",
        "safeReadOnly": True,
        "args": [],
        "requiresArgs": False,
        "allowRun": False,
        "allowMissing": False,
        "buildProject": "",
        "replacesDuplicates": [],
        "mutuallyExclusiveWith": [],
        "aliases": [],
        "alternativeGroup": "",
        "priority": 0,
        "notes": "",
    }
    base.update(kwargs)
    return base


# ---------------------------------------------------------------------------
# PrivFu exe routes. Each route is the specific primitive/mechanism, not just
# the tool name, so alternative GetSystem routes remain distinct and prioritizable.
# ---------------------------------------------------------------------------
PRIV_ROUTES = {
    "EfsPotato": ("TokenManipulation", "GetSystemViaEfsRpc", "EfsRpcNamedPipeImpersonation", ["IsElevated", "HasSeImpersonate"], 10, "GetSystem"),
    "NamedPipeClient": ("TokenManipulation", "AssistNamedPipeImpersonation", "NamedPipeClientHelper", [], 0, ""),
    "NamedPipeImpersonation": ("TokenManipulation", "GetSystemViaNamedPipe", "NamedPipeServiceTask", ["IsElevated", "HasSeImpersonate"], 20, "GetSystem"),
    "PrintSpoofer": ("TokenManipulation", "GetSystemViaPrintSpoofer", "PrintSpooferNamedPipeImpersonation", ["IsElevated", "HasSeImpersonate"], 30, "GetSystem"),
    "SystemServiceExec": ("ServiceControl", "GetSystemViaServiceExec", "ServiceBinaryCreateExec", ["IsElevated"], 40, "GetSystem"),
    "SystemTaskExec": ("ServiceControl", "GetSystemViaTaskExec", "ScheduledTaskCreateExec", ["IsElevated"], 50, "GetSystem"),
    "TokenStealing": ("TokenManipulation", "TokenTheftAndSpawn", "TokenDuplicateSpawn", ["IsElevated"], 0, ""),
    "WfpTokenDup": ("TokenManipulation", "TokenDuplicateWfp", "WfpTokenDuplicate", ["IsElevated"], 0, ""),
    "CreateAssignTokenVariant": ("TokenManipulation", "EoPKernelWriteAssignToken", "CreateTokenAssignPrimaryToken", ["IsElevated", "HasSeCreateToken", "HasSeAssignPrimaryToken"], 0, ""),
    "CreateImpersonateTokenVariant": ("TokenManipulation", "EoPKernelWriteImpersonateToken", "CreateTokenImpersonate", ["IsElevated", "HasSeCreateToken", "HasSeImpersonate"], 0, ""),
    "CreateTokenVariant": ("TokenManipulation", "EoPKernelWriteCreateToken", "CreateTokenOnly", ["IsElevated", "HasSeCreateToken"], 0, ""),
    "DebugInjectionVariant": ("TokenManipulation", "GetSystemViaDebugInjection", "DebugInjectionWinlogon", ["IsElevated", "HasSeDebug"], 0, ""),
    "DebugUpdateProcVariant": ("TokenManipulation", "GetSystemViaDebugUpdateProc", "DebugUpdateProcThreadAttribute", ["IsElevated", "HasSeDebug"], 0, ""),
    "RestoreServiceModificationVariant": ("ServiceControl", "GetSystemViaServiceRestoreDacl", "ServiceDaclRestoreWithHijackShell", ["IsElevated", "HasSeRestore"], 0, ""),
    "SecondaryLogonVariant": ("TokenManipulation", "GetSystemViaSecondaryLogon", "SecondaryLogonCreateTokenImpersonate", ["IsElevated", "HasSeCreateToken", "HasSeImpersonate"], 0, ""),
    "TakeOwnershipServiceModificationVariant": ("ServiceControl", "GetSystemViaServiceTakeOwnershipDacl", "ServiceDaclTakeOwnershipWithHijackShell", ["IsElevated", "HasSeTakeOwnership"], 0, ""),
    "TcbS4uAssignTokenVariant": ("TokenManipulation", "GetSystemViaTcbS4UAssign", "TcbS4UAssignToken", ["IsElevated", "HasSeTcb"], 0, ""),
    "TcbS4uImpersonationVariant": ("TokenManipulation", "GetSystemViaTcbS4UImpersonation", "TcbS4UThreadImpersonation", ["IsElevated", "HasSeTcb"], 0, ""),
    "BackgroundShell": ("TokenManipulation", "TcbBackgroundShell", "TcbAssignPrimaryTokenBackground", ["IsElevated", "HasSeTcb", "HasSeAssignPrimaryToken"], 0, ""),
    "DesktopShell": ("TokenManipulation", "TcbDesktopShell", "TcbDesktopSessionShell", ["IsElevated", "HasSeTcb", "HasSeAssignPrimaryToken"], 0, ""),
    "S4ULogonShell": ("TokenManipulation", "S4ULogonTrustedInstaller", "S4ULogonShell", ["IsElevated", "HasSeTcb"], 0, ""),
    "ServiceShell": ("TokenManipulation", "ServiceLogonTrustedInstallerGroup", "ServiceLogonShell", ["IsElevated", "HasSeTcb"], 0, ""),
    "VirtualShell": ("TokenManipulation", "VirtualAccountTrustedInstallerGroup", "VirtualAccountShell", ["IsElevated", "HasSeTcb"], 0, ""),
    "PrivMan": ("DeviceDriver", "ManagePrivManDriver", "PrivManDeviceManager", ["IsElevated"], 0, ""),
    "SeAuditPrivilegePoC": ("PrivilegeEscalation", "UseSeAudit", "SeAuditEventCreate", ["IsElevated", "HasSeAudit"], 0, ""),
    "SeBackupPrivilegePoC": ("PrivilegeEscalation", "UseSeBackup", "SeBackupSAMDump", ["IsElevated", "HasSeBackup"], 0, ""),
    "SeCreatePagefilePrivilegePoC": ("PrivilegeEscalation", "UseSeCreatePagefile", "SeCreatePagefileConfig", ["IsElevated", "HasSeCreatePagefile"], 0, ""),
    "SeCreateTokenPrivilegePoC": ("PrivilegeEscalation", "UseSeCreateToken", "SeCreateTokenCreate", ["IsElevated", "HasSeCreateToken"], 0, ""),
    "SeDebugPrivilegePoC": ("PrivilegeEscalation", "UseSeDebug", "SeDebugWinlogonSpawn", ["IsElevated", "HasSeDebug"], 0, ""),
    "SeLockMemoryPrivilegePoC": ("PrivilegeEscalation", "UseSeLockMemory", "SeLockMemoryPages", ["IsElevated", "HasSeLockMemory"], 0, ""),
    "SeRestorePrivilegePoC": ("PrivilegeEscalation", "UseSeRestore", "SeRestoreFileRegistry", ["IsElevated", "HasSeRestore"], 0, ""),
    "SeSecurityPrivilegePoC": ("PrivilegeEscalation", "UseSeSecurity", "SeSecurityDescriptorAudit", ["IsElevated", "HasSeSecurity"], 0, ""),
    "SeShutdownPrivilegePoC": ("PrivilegeEscalation", "UseSeShutdown", "SeShutdownReboot", ["IsElevated", "HasSeShutdown"], 0, ""),
    "SeSystemEnvironmentPrivilegePoC": ("PrivilegeEscalation", "UseSeSystemEnvironment", "SeSystemEnvironmentUEFI", ["IsElevated", "HasSeSystemEnvironment"], 0, ""),
    "SeTakeOwnershipPrivilegePoC": ("PrivilegeEscalation", "UseSeTakeOwnership", "SeTakeOwnershipFileObject", ["IsElevated", "HasSeTakeOwnership"], 0, ""),
    "SeTcbPrivilegePoC": ("PrivilegeEscalation", "UseSeTcb", "SeTcbTcbOperation", ["IsElevated", "HasSeTcb"], 0, ""),
    "SeTrustedCredManAccessPrivilegePoC": ("PrivilegeEscalation", "UseSeTrustedCredManAccess", "SeTrustedCredManAccess", ["IsElevated", "HasSeTrustedCredManAccess"], 0, ""),
    "S4uDelegator": ("TokenManipulation", "S4UDelegationLookup", "S4UDelegationAccountLookup", ["IsElevated", "HasSeTcb"], 0, ""),
    "SwitchPriv": ("TokenManipulation", "ToggleTokenPrivileges", "TokenPrivilegeToggle", ["IsElevated"], 0, ""),
    "TokenAssignor": ("TokenManipulation", "TokenAssignmentMethods", "TokenAssignMethods", ["IsElevated"], 0, ""),
    "TokenDump": ("TokenManipulation", "DumpProcessTokens", "TokenDumpHandles", ["IsElevated"], 0, ""),
    "GetNewCapabilityName": ("TokenManipulation", "LookupCapabilityName", "CapabilityNameLookup", ["IsElevated"], 0, ""),
    "TrustExec": ("TokenManipulation", "TrustedInstallerProcessExec", "TrustedInstallerExec", ["IsElevated", "HasSeTcb"], 0, ""),
    "UserRightsUtil": ("AccountPolicy", "ManageUserRightsAssignments", "UserRightsManagement", ["IsElevated"], 0, ""),
}

# Tools that need command-line arguments for a meaningful live run.
NEEDS_ARGS = {
    "NamedPipeClient", "EfsPotato", "NamedPipeImpersonation", "PrintSpoofer",
    "SystemServiceExec", "SystemTaskExec", "TokenStealing", "CreateAssignTokenVariant",
    "CreateImpersonateTokenVariant", "CreateTokenVariant", "DebugInjectionVariant",
    "DebugUpdateProcVariant", "RestoreServiceModificationVariant",
    "SecondaryLogonVariant", "TakeOwnershipServiceModificationVariant",
    "TcbS4uAssignTokenVariant", "TcbS4uImpersonationVariant", "BackgroundShell",
    "DesktopShell", "S4ULogonShell", "ServiceShell", "VirtualShell", "PrivMan",
    "S4uDelegator", "SwitchPriv", "TokenAssignor", "TokenDump", "TrustExec",
    "UserRightsUtil",
}

READ_ONLY_HELPERS = {"GetNewCapabilityName", "NamedPipeClient"}


def privfu_component(t: dict) -> dict:
    name = t["name"]
    section = t["section"]
    status = t.get("status", "")
    artifact = t["artifact"]
    compile_only = "compile-only" in status.lower() or not t.get("runnable", False)

    if artifact.startswith("artifacts/Release/"):
        lab_path = f"bin/windows-x64/PoCs/{section}/{name}.exe"
    elif artifact.startswith("artifacts/CompileOnly/"):
        lab_path = f"bin/windows-x64/CompileOnly/{name}.exe"
    else:
        lab_path = artifact

    subsystem, intent, route, preconds, priority, group = PRIV_ROUTES[name]
    return comp(
        id=f"privfu-{slug(name)}",
        source="PrivFu",
        subsystem=subsystem,
        intent=intent,
        route=route,
        description=t.get("purpose") or f"PrivFu module {name}.",
        preconditions=preconds,
        handlerType="NativeBinary",
        entryPoint="",
        artifactPath=lab_path,
        state="BuildRequired" if compile_only else "Runnable",
        safeReadOnly=(name in READ_ONLY_HELPERS),
        args=[],
        requiresArgs=(name in NEEDS_ARGS),
        allowRun=not compile_only,
        allowMissing=False,
        buildProject="",
        replacesDuplicates=[],
        mutuallyExclusiveWith=[],
        aliases=[],
        alternativeGroup=group,
        priority=priority,
        notes=t.get("notes", ""),
    )


def native_component(t: dict) -> dict:
    name = t["name"]
    kind = t.get("kind", "dll")
    artifact = t.get("artifact") or ""
    if name == "PrivManDrv":
        return comp(
            id="privfu-privman-drv",
            source="PrivFu",
            subsystem="DeviceDriver",
            intent="ProvisionPrivManDriver",
            route="KernelDriverBuild",
            description="PrivMan kernel driver; not built in the LabKit bundle. Requires Windows/WDK.",
            preconditions=["IsElevated"],
            handlerType="NativeBinary",
            artifactPath="bin/windows-x64/PrivManDrv.sys",
            state="BuildRequired",
            safeReadOnly=False,
            allowRun=False,
            allowMissing=True,
            buildProject="",
            notes="Documented missing exception: driver is not built; PrivMan.exe remains a user-mode manager.",
        )
    if kind == "dbgeng":
        return comp(
            id="privfu-priveditor",
            source="PrivFu",
            subsystem="DebuggerExtension",
            intent="ReadEditTokenPrivileges",
            route="WinDbgExtension",
            description=t.get("purpose") or "WinDbg extension for token privilege inspection/editing.",
            preconditions=[],
            handlerType="DbgEngExtension",
            artifactPath="bin/windows-x64/Libraries/PrivEditor.dll",
            state="ReferenceOnly",
            safeReadOnly=True,
            notes="Load with .load under WinDbg; not a console executable.",
        )
    return comp(
        id=f"privfu-{slug(name)}-lib",
        source="PrivFu",
        subsystem="NativeLibrary",
        intent=f"ProvideHelperApi:{name}",
        route=f"NativeDll:{name}",
        description=t.get("purpose") or f"PrivFu native helper library {name}.",
        preconditions=[],
        handlerType="Library",
        artifactPath=f"bin/windows-x64/Libraries/{name if name.lower().endswith('.dll') else name + '.dll'}",
        state="ReferenceOnly",
        safeReadOnly=True,
        notes="Load through the intended host/debugger; not a standalone console app.",
    )


def frontend_component(name: str, path: str, state: str = "Runnable") -> dict:
    return comp(
        id=f"privfu-{slug(name)}-frontend",
        source="PrivFu",
        subsystem="Automation",
        intent=f"ListOrPlanPrivFu:{name}",
        route=f"GoCliFrontend:{name}",
        description=f"PrivFu front end: {name}.",
        preconditions=[],
        handlerType="NativeBinary",
        artifactPath=path,
        state=state,
        safeReadOnly=True,
        notes="Front end for inventory/selection/planning; PoC execution still requires explicit opt-in.",
    )


# ---------------------------------------------------------------------------
# Cookbook components
# ---------------------------------------------------------------------------
COOKBOOK_COMPONENTS = [
    comp(
        id="cb-always-install-elevated", source="Cookbook", subsystem="InstallerPolicy",
        intent="EnableAlwaysInstallElevated", route="RegistryPolicyHklmHkcu",
        description="Enables AlwaysInstallElevated under HKLM/HKCU installer policy.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/AlwaysInstallElevated.ps1", state="Runnable",
        safeReadOnly=False, notes="Upstream setup script; mutates installer policy.",
    ),
    comp(
        id="cb-answer-files", source="Cookbook", subsystem="AnswerFile",
        intent="ConfigureUnattendFile", route="CopyUnattendToPanther",
        description="Copies/places an unattend answer file for Windows installation/setup.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/AnswerFiles.ps1", state="Runnable",
        safeReadOnly=False, notes="Upstream setup script.",
    ),
    comp(
        id="cb-enable-uac", source="Cookbook", subsystem="UAC",
        intent="EnableUserAccountControl", route="RegistryEnableLUARestart",
        description="Enables UAC/EnableLUA and restarts the host.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/EnableUAC.ps1", state="Runnable",
        safeReadOnly=False, notes="Upstream setup script; may restart.",
    ),
    comp(
        id="cb-hardcoded-dotnet", source="Cookbook", subsystem="CredentialStorage",
        intent="DeployHardcodedLabCredential", route="DotNetAppBinary",
        description="Deploys the hardcoded .NET app credential lab scenario.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/HardcodedCredentialsDotNetApp.ps1", state="Runnable",
        safeReadOnly=False, notes="Distinct route from the Java app variant.",
    ),
    comp(
        id="cb-hardcoded-java", source="Cookbook", subsystem="CredentialStorage",
        intent="DeployHardcodedLabCredential", route="JavaJarBinary",
        description="Deploys the hardcoded Java app credential lab scenario.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/HardcodedCredentialsJavaApp.ps1", state="Runnable",
        safeReadOnly=False, notes="Distinct route from the .NET app variant.",
    ),
    comp(
        id="cb-logon-registry-runkeys", source="Cookbook", subsystem="RegistryAutorun",
        intent="RunKeyPersistence", route="RegAddRunKey",
        description="Creates a Run/RunOnce registry autorun entry.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/LogonAutostartExecutionRegistryRunKeys.ps1", state="Runnable",
        safeReadOnly=False, notes="Distinct route from the startup-folder variant.",
    ),
    comp(
        id="cb-logon-startup-folder", source="Cookbook", subsystem="StartupFolderAutorun",
        intent="StartupFolderPersistence", route="CopyShortcutExe",
        description="Places an executable/shortcut in a startup folder.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/LogonAutostartExecutionStartupFolder.ps1", state="Runnable",
        safeReadOnly=False, notes="Distinct route from the registry Run-key variant.",
    ),
    comp(
        id="cb-sebackup", source="Cookbook", subsystem="PrivilegeEscalation",
        intent="BackupPrivilegeSAMDump", route="AdjustTokenPrivilegeDumpSAM",
        description="Enables SeBackupPrivilege and dumps SAM/security material.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/SeBackupPrivilege.ps1", state="Runnable",
        safeReadOnly=False, notes="Distinct privilege route from SeImpersonate.",
    ),
    comp(
        id="cb-seimpersonate", source="Cookbook", subsystem="PrivilegeEscalation",
        intent="ImpersonatePrivilegeSystemShell", route="AdjustTokenImpersonateSpawn",
        description="Enables SeImpersonatePrivilege and spawns a privileged shell.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/SeImpersonatePrivilege.ps1", state="Runnable",
        safeReadOnly=False, notes="Distinct privilege route from SeBackup.",
    ),
    comp(
        id="cb-weak-registry", source="Cookbook", subsystem="RegistryAcls",
        intent="PermitWeakRegistryServiceAcl", route="RegDaclPermitUsers",
        description="Weakens a service registry key ACL for Users/Everyone.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/WeakRegistryPermissions.ps1", state="Runnable",
        safeReadOnly=False, notes="Registry ACL route, distinct from service DACL/file ACL routes.",
    ),
    comp(
        id="cb-weak-service-binary", source="Cookbook", subsystem="ServiceControl",
        intent="PermitWeakServiceBinaryAcl", route="FileDaclPermitUsers",
        description="Weakens a service binary file ACL so Users can modify the executable.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/WeakServiceBinaryPermissions.ps1", state="Runnable",
        safeReadOnly=False, notes="File ACL route, distinct from service DACL and unquoted-path routes.",
    ),
    comp(
        id="cb-weak-service", source="Cookbook", subsystem="ServiceControl",
        intent="PermitWeakServiceDacl", route="ServiceSddlPermitWriteDac",
        description="Weakens a service DACL via SDDL so Users can modify service configuration.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="cookbook/Scripts/WeakServicePermissions.ps1", state="Runnable",
        safeReadOnly=False, notes="Service DACL/SDDL route, distinct from file ACL and unquoted-path routes.",
    ),
    # Canonical fixed/patched scripts. Original upstream scripts are recorded as
    # deprecated assets/aliases instead of duplicate components.
    comp(
        id="cb-enable-local-admin-fixed", source="Cookbook", subsystem="LocalAccounts",
        intent="EnableBuiltInAdministrator", route="NetLocalGroupUserAdd",
        description="Fixed lab helper: enables the local Administrator account with a supplied/prompted password and optional -NoRestart.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="bin/tools/fixed/EnableLocalAdmin.ps1", state="Runnable",
        safeReadOnly=False, args=["-NoRestart"], requiresArgs=False,
        replacesDuplicates=["cookbook/Scripts/EnableLocalAdmin.ps1"],
        notes="Patched replacement for the hardcoded/restarting upstream script.",
    ),
    comp(
        id="cb-stored-creds-runas-fixed", source="Cookbook", subsystem="CredentialStorage",
        intent="StoredRunasCredentialExposure", route="CmdkeyGenericCredential",
        description="Fixed lab helper: stores a runas credential in Credential Manager with a supplied/prompted SecureString.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="bin/tools/fixed/StoredCredentialsRunas.ps1", state="Runnable",
        safeReadOnly=False, args=[], requiresArgs=False,
        replacesDuplicates=["cookbook/Scripts/StoredCredentialsRunas.ps1"],
        notes="Patched replacement for the upstream *** placeholder/hardcoded credential script.",
    ),
    comp(
        id="cb-stored-creds-winlogon-fixed", source="Cookbook", subsystem="CredentialStorage",
        intent="WinlogonAutoLogonCredentialExposure", route="WinlogonDefaultPasswordRegistry",
        description="Fixed lab helper: configures Winlogon auto-logon with a supplied/prompted password and optional -NoRestart.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="bin/tools/fixed/StoredCredentialsWinlogon.ps1", state="Runnable",
        safeReadOnly=False, args=["-NoRestart"], requiresArgs=False,
        replacesDuplicates=["cookbook/Scripts/StoredCredentialsWinlogon.ps1"],
        notes="Patched replacement for the hardcoded/restarting upstream script.",
    ),
    comp(
        id="cb-turn-off-av-fixed", source="Cookbook", subsystem="DefenderPolicy",
        intent="DisableAvProtection", route="SetMpPreferenceDisableRealtime",
        description="Fixed lab helper: disables Defender components via MpPreference/policy with key creation and optional -NoRestart.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="bin/tools/fixed/TurnOffAV.ps1", state="Runnable",
        safeReadOnly=False, args=["-NoRestart"], requiresArgs=False,
        replacesDuplicates=["cookbook/Scripts/TurnOffAV.ps1"],
        notes="Patched replacement for the upstream missing-key/restart bug.",
    ),
    comp(
        id="cb-unquoted-service-fixed", source="Cookbook", subsystem="ServiceControl",
        intent="ProvisionUnquotedServicePath", route="ScCreateUnquotedBinaryPath",
        description="Fixed lab helper: provisions a vulnerable unquoted service path using a quoted-safe mkdir and Service 1 binary.",
        preconditions=["IsElevated"], handlerType="PowerShellScript",
        artifactPath="bin/tools/fixed/UnquotedServicePath.ps1", state="Runnable",
        safeReadOnly=False, args=[], requiresArgs=False,
        replacesDuplicates=["cookbook/Scripts/UnquotedServicePath.ps1"],
        notes="Patched replacement for the unquoted mkdir bug; still intentionally vulnerable lab config.",
    ),
    # Documentation-only techniques with no setup script.
    comp(
        id="cb-leaked-github-reference", source="Cookbook", subsystem="CredentialStorage",
        intent="ReferenceLeakedCredentials", route="DocumentationGitHubRepository",
        description="Reference-only guidance for leaked credentials in a GitHub repository.",
        preconditions=[], handlerType="ReferenceOnly",
        artifactPath="cookbook/Notes/LeakedCredentialsGitHubRepository.md", state="ReferenceOnly",
        safeReadOnly=True, notes="Documentation/analysis reference; no automated mutation.",
    ),
    comp(
        id="cb-leaked-hardcoded-reference", source="Cookbook", subsystem="CredentialStorage",
        intent="ReferenceLeakedCredentials", route="DocumentationHardcodedCredentials",
        description="Reference-only guidance for hardcoded credentials in applications.",
        preconditions=[], handlerType="ReferenceOnly",
        artifactPath="cookbook/Notes/LeakedCredentialsHardcodedCredentials.md", state="ReferenceOnly",
        safeReadOnly=True, notes="Documentation/analysis reference; no automated mutation.",
    ),
    comp(
        id="cb-leaked-powershell-history-reference", source="Cookbook", subsystem="CredentialStorage",
        intent="ReferenceLeakedCredentials", route="DocumentationPowerShellHistory",
        description="Reference-only guidance for secrets recoverable from PowerShell history.",
        preconditions=[], handlerType="ReferenceOnly",
        artifactPath="cookbook/Notes/LeakedCredentialsPowerShellHistory.md", state="ReferenceOnly",
        safeReadOnly=True, notes="Documentation/analysis reference; no automated mutation.",
    ),
    comp(
        id="cb-uac-bypass-reference", source="Cookbook", subsystem="UAC",
        intent="ReferenceUACBypass", route="DocumentationUACBypass",
        description="Reference-only guidance for UAC bypass techniques.",
        preconditions=[], handlerType="ReferenceOnly",
        artifactPath="cookbook/Notes/UACBypass.md", state="ReferenceOnly",
        safeReadOnly=True, notes="Documentation/analysis reference; no automated mutation.",
    ),
    comp(
        id="cookbook-dll-hijacking-reference", source="Cookbook", subsystem="DLLSearchOrder",
        intent="ReferenceDllHijacking", route="ImageOnlyDocumentation",
        description="Reference-only DllHijacking notes backed by image-only evidence; no executable PoC.",
        preconditions=[], handlerType="ReferenceOnly",
        artifactPath="cookbook/Added-Notes/DllHijacking.md", state="ReferenceOnly",
        safeReadOnly=True, notes="Image-only/incomplete; manual review required.",
    ),
    # Build targets.
    comp(
        id="cb-build-customdotnet", source="Cookbook", subsystem="Build",
        intent="BuildCustomDotNetApp", route="DotNetBuild",
        description="Builds the CustomDotNetApp C# project.",
        preconditions=[], handlerType="BuildProject",
        buildProject="cookbook/Build/CustomDotNetApp.csproj", artifactPath="cookbook/Build/CustomDotNetApp.csproj",
        state="BuildRequired", safeReadOnly=True, allowRun=True, allowMissing=True,
        notes="Build-only; does not execute the resulting payload.",
    ),
    comp(
        id="cb-build-ncv", source="Cookbook", subsystem="Build",
        intent="BuildNCV", route="DotNetBuild",
        description="Builds the NCV C# project.",
        preconditions=[], handlerType="BuildProject",
        buildProject="cookbook/Build/NCV.csproj", artifactPath="cookbook/Build/NCV.csproj",
        state="BuildRequired", safeReadOnly=True, allowRun=True, allowMissing=True,
        notes="Build-only; does not execute the resulting payload.",
    ),
    comp(
        id="cb-build-service1", source="Cookbook", subsystem="Build",
        intent="BuildService1", route="DotNetBuild",
        description="Builds the Service1 C# project.",
        preconditions=[], handlerType="BuildProject",
        buildProject="cookbook/Build/Service1.csproj", artifactPath="cookbook/Build/Service1.csproj",
        state="BuildRequired", safeReadOnly=True, allowRun=True, allowMissing=True,
        notes="Build-only; does not execute the resulting payload.",
    ),
    comp(
        id="cb-build-service2", source="Cookbook", subsystem="Build",
        intent="BuildService2", route="DotNetBuild",
        description="Builds the Service2 C# project.",
        preconditions=[], handlerType="BuildProject",
        buildProject="cookbook/Build/Service2.csproj", artifactPath="cookbook/Build/Service2.csproj",
        state="BuildRequired", safeReadOnly=True, allowRun=True, allowMissing=True,
        notes="Build-only; does not execute the resulting payload.",
    ),
    comp(
        id="cb-build-service3", source="Cookbook", subsystem="Build",
        intent="BuildService3", route="DotNetBuild",
        description="Builds the Service3 C# project.",
        preconditions=[], handlerType="BuildProject",
        buildProject="cookbook/Build/Service3.csproj", artifactPath="cookbook/Build/Service3.csproj",
        state="BuildRequired", safeReadOnly=True, allowRun=True, allowMissing=True,
        notes="Build-only; does not execute the resulting payload.",
    ),
    comp(
        id="cb-build-service4", source="Cookbook", subsystem="Build",
        intent="BuildService4", route="DotNetBuild",
        description="Builds the Service4 C# project.",
        preconditions=[], handlerType="BuildProject",
        buildProject="cookbook/Build/Service4.csproj", artifactPath="cookbook/Build/Service4.csproj",
        state="BuildRequired", safeReadOnly=True, allowRun=True, allowMissing=True,
        notes="Build-only; does not execute the resulting payload.",
    ),
    comp(
        id="cb-build-script", source="LabKit", subsystem="Build",
        intent="BuildCookbookProjects", route="DotNetBuildScript",
        description="Runs the generated Cookbook build helper (dotnet build/checksums).",
        preconditions=[], handlerType="PowerShellScript",
        artifactPath="cookbook/Build/Build-Cookbook.ps1", state="Runnable",
        safeReadOnly=True, args=["-Configuration", "Release"], requiresArgs=False,
        notes="Build orchestration only; payloads are not executed.",
    ),
    comp(
        id="labkit-privescenum", source="LabKit", subsystem="Enumeration",
        intent="ReadOnlyEnumeration", route="PrivescEnumScript",
        description="Read-only PrivescEnum-style enumeration/help wrapper.",
        preconditions=[], handlerType="PowerShellScript",
        artifactPath="cookbook/Extra/PrivescEnum.ps1", state="Runnable",
        safeReadOnly=True, notes="Read-only enumerator; no exploitation.",
    ),
    comp(
        id="labkit-common-helpers", source="LabKit", subsystem="Automation",
        intent="SharedHelpers", route="CommonHelperLibrary",
        description="Shared host context, privilege, ACL, service, and registry helper library.",
        preconditions=[], handlerType="Library",
        artifactPath="bin/tools/core/LabKit.Common.ps1", state="ReferenceOnly",
        safeReadOnly=True, notes="Dot-sourced by the orchestrator/fixed scripts; not executed directly.",
    ),
    comp(
        id="cookbook-pictures", source="Cookbook", subsystem="Documentation",
        intent="ReferenceImagery", route="PictureLibrary",
        description="Reference image library for cookbook techniques.",
        preconditions=[], handlerType="ReferenceOnly",
        artifactPath="cookbook/Pictures", state="ReferenceOnly",
        safeReadOnly=True, notes="Assets are referenced by notes/build components.",
    ),
    comp(
        id="cookbook-docs", source="Cookbook", subsystem="Documentation",
        intent="ReferenceDocumentation", route="DocumentationLibrary",
        description="Cookbook README, generated inventories/runbooks, and documentation assets.",
        preconditions=[], handlerType="ReferenceOnly",
        artifactPath="cookbook/README.md", state="ReferenceOnly",
        safeReadOnly=True, notes="Documentation/generator outputs; not execution components.",
    ),
]


def build_component_for_source(path: Path) -> str:
    name = path.name.lower()
    if name.startswith("customdotnetapp") or name.startswith("projectinstaller.customdotnet"):
        return "cb-build-customdotnet"
    if name.startswith("ncv"):
        return "cb-build-ncv"
    if name.startswith("service1") or name.startswith("service_1"):
        return "cb-build-service1"
    if name.startswith("service2"):
        return "cb-build-service2"
    if name.startswith("service3"):
        return "cb-build-service3"
    if name.startswith("service4"):
        return "cb-build-service4"
    if name == "unattend.xml":
        return "cb-answer-files"
    if name in {"cmdasp.aspx", "index.html"}:
        return "cb-seimpersonate"
    if name.startswith("customjavaapp") or name == "manifest.mf":
        return "cb-hardcoded-java"
    return "cookbook-docs"


def cookbook_component_for_script(path: Path) -> str:
    name = path.name.lower()
    fixed_map = {
        "enablelocaladmin.ps1": "cb-enable-local-admin-fixed",
        "storedcredentialsrunas.ps1": "cb-stored-creds-runas-fixed",
        "storedcredentialswinlogon.ps1": "cb-stored-creds-winlogon-fixed",
        "turnoffav.ps1": "cb-turn-off-av-fixed",
        "unquotedservicepath.ps1": "cb-unquoted-service-fixed",
    }
    if name in fixed_map:
        return fixed_map[name]
    simple_map = {
        "alwaysinstallelevated.ps1": "cb-always-install-elevated",
        "answerfiles.ps1": "cb-answer-files",
        "enableuac.ps1": "cb-enable-uac",
        "hardcodedcredentialsdotnetapp.ps1": "cb-hardcoded-dotnet",
        "hardcodedcredentialsjavaapp.ps1": "cb-hardcoded-java",
        "logonautostartexecutionregistryrunkeys.ps1": "cb-logon-registry-runkeys",
        "logonautostartexecutionstartupfolder.ps1": "cb-logon-startup-folder",
        "sebackupprivilege.ps1": "cb-sebackup",
        "seimpersonateprivilege.ps1": "cb-seimpersonate",
        "weakregistrypermissions.ps1": "cb-weak-registry",
        "weakservicebinarypermissions.ps1": "cb-weak-service-binary",
        "weakservicepermissions.ps1": "cb-weak-service",
    }
    return simple_map.get(name, "cookbook-docs")


def note_component_for_note(path: Path) -> str:
    name = path.name.lower()
    if name == "dllhijacking.md":
        return "cookbook-dll-hijacking-reference"
    if name == "leakedcredentialsgithubrepository.md":
        return "cb-leaked-github-reference"
    if name == "leakedcredentialshardcodedcredentials.md":
        return "cb-leaked-hardcoded-reference"
    if name == "leakedcredentialspowershellhistory.md":
        return "cb-leaked-powershell-history-reference"
    if name == "uacbypass.md":
        return "cb-uac-bypass-reference"
    return cookbook_component_for_script(path)


def main():
    tools = json.loads(TOOLS.read_text(encoding="utf-8"))
    components = []

    # PrivFu executables (42 runnable + 2 COM stubs) and native entries.
    for t in tools.get("tools", []):
        components.append(privfu_component(t))
    for t in tools.get("native", []):
        components.append(native_component(t))

    # Front ends.
    components.append(frontend_component("privfuctl", "bin/windows-x64/privfuctl.exe"))
    components.append(frontend_component("privfuctl-arm64", "bin/windows-arm64/privfuctl-arm64.exe"))
    components.append(frontend_component("privfuctl-linux", "bin/linux/privfuctl-linux"))

    # Cookbook components.
    components.extend(COOKBOOK_COMPONENTS)

    # Deprecated original scripts / aliases: assets, not live components.
    assets = []

    def add_asset(path: Path, kind: str, mapped_by: str, **extra):
        item = {
            "id": f"asset-{slug(path.relative_to(ROOT).as_posix())}",
            "source": "Cookbook" if path.is_relative_to(ROOT / "cookbook") else "PrivFu",
            "kind": kind,
            "path": rel(path),
            "bytes": path.stat().st_size if path.is_file() else 0,
            "sha256": sha256(path) if path.is_file() else "",
            "mappedBy": mapped_by,
            "state": "ReferenceOnly",
        }
        item.update(extra)
        assets.append(item)

    # Every cookbook file becomes an asset for coverage/hash/mapping.
    cookbook_root = ROOT / "cookbook"
    for p in sorted(cookbook_root.rglob("*")):
        if not p.is_file():
            continue
        r = p.relative_to(ROOT)
        # Skip compatibility alias dirs generated for the upstream script.
        if any(part in r.parts for part in ("Lab-Setup-Scripts", "Lab-Setup-Source-Code", "Lab-Setup-Binary")):
            continue
        if p.name == "LabKit.Common.ps1":
            continue
        if p.suffix.lower() == ".ps1":
            kind = "script"
        elif p.suffix.lower() in {".cs", ".java", ".class", ".mf", ".aspx", ".html", ".xml"}:
            kind = "source"
        elif p.suffix.lower() in {".exe", ".dll", ".jar"}:
            kind = "binary"
        elif p.suffix.lower() in {".png", ".jpg", ".jpeg", ".gif", ".bmp", ".svg", ".webp"}:
            kind = "image"
        elif p.suffix.lower() in {".csproj", ".sln"}:
            kind = "build"
        else:
            kind = "docs"

        if p.parent.name == "Scripts" and p.name.lower() in {
            "enablelocaladmin.ps1", "storedcredentialsrunas.ps1",
            "storedcredentialswinlogon.ps1", "turnoffav.ps1", "unquotedservicepath.ps1",
        }:
            mapped = cookbook_component_for_script(p)
            add_asset(p, kind, mapped, deprecated=True, replacement=f"bin/tools/fixed/{p.name}")
        elif p.parent.name == "fixed":
            add_asset(p, kind, cookbook_component_for_script(p), alias_of="bin/tools/fixed")
        elif p.parent.name == "Pictures":
            add_asset(p, kind, "cookbook-pictures")
        elif p.parent.name == "Notes":
            add_asset(p, kind, note_component_for_note(p))
        elif p.parent.name == "Added-Notes":
            add_asset(p, kind, "cookbook-dll-hijacking-reference" if p.name.lower() == "dllhijacking.md" else "cb-stored-creds-winlogon-fixed")
        elif p.parent.name == "Build":
            if p.name.lower().endswith(".csproj"):
                add_asset(p, kind, build_component_for_source(p))
            elif p.name.lower() == "build-cookbook.ps1":
                add_asset(p, kind, "cb-build-script")
            elif p.name.lower() == "cookbook.sln":
                add_asset(p, kind, "cb-build-script")
            else:
                add_asset(p, kind, build_component_for_source(p))
        elif p.parent.name == "Source":
            add_asset(p, kind, build_component_for_source(p))
        elif p.parent.name == "Binaries":
            if p.name.lower().startswith("service"):
                add_asset(p, kind, "cb-build-service1" if "1" in p.stem else "cb-build-service2")
            elif p.name.lower().startswith("customdotnet"):
                add_asset(p, kind, "cb-build-customdotnet")
            elif p.name.lower().startswith("customjava"):
                add_asset(p, kind, "cb-hardcoded-java")
            elif p.name.lower().startswith("ncv"):
                add_asset(p, kind, "cb-build-ncv")
            else:
                add_asset(p, kind, "cookbook-docs")
        elif p.parent.name == "Extra":
            add_asset(p, kind, "labkit-privescenum")
        else:
            add_asset(p, kind, "cookbook-docs")

    # Fixed-script canonical components are also assets from cookbook/fixed and
    # bin/tools/fixed so every duplicate physical copy is traceable.
    for d in (ROOT / "cookbook" / "fixed", ROOT / "bin" / "tools" / "fixed", ROOT / "bin" / "windows-x64" / "fixed"):
        if not d.exists():
            continue
        for p in sorted(d.glob("*.ps1")):
            add_asset(p, "script", cookbook_component_for_script(p), alias_of="bin/tools/fixed")

    # PrFu tool inventory/help/registry assets.
    for p in [ROOT / "automation" / "tools.json", ROOT / "automation" / "component-actions.json"]:
        if p.exists():
            add_asset(p, "metadata", "labkit-common-helpers")

    # De-duplicate assets by path (keep first/richest).
    by_path = {}
    for a in assets:
        by_path.setdefault(a["path"], a)
    assets = list(by_path.values())

    # Enforce unique component IDs and signatures before writing.
    seen_ids = set()
    seen_sigs = set()
    for c in components:
        if not c["id"]:
            raise SystemExit("Component missing id")
        if c["id"] in seen_ids:
            raise SystemExit(f"Duplicate component id: {c['id']}")
        seen_ids.add(c["id"])
        sig = (c["subsystem"], c["intent"], c["route"])
        if sig in seen_sigs:
            raise SystemExit(f"Duplicate component signature: {sig} ({c['id']})")
        seen_sigs.add(sig)

    manifest = {
        "schemaVersion": "1.0.0",
        "generated": "manual/generated by Generate-ComponentRegistry.py",
        "sharedPreconditions": {
            "IsElevated": "Test-CurrentUserElevated",
            "HasSeImpersonate": "Test-TokenPrivilege -Name SeImpersonatePrivilege",
            "HasSeDebug": "Test-TokenPrivilege -Name SeDebugPrivilege",
            "HasSeCreateToken": "Test-TokenPrivilege -Name SeCreateTokenPrivilege",
            "HasSeAssignPrimaryToken": "Test-TokenPrivilege -Name SeAssignPrimaryTokenPrivilege",
            "HasSeTcb": "Test-TokenPrivilege -Name SeTcbPrivilege",
            "HasSeRestore": "Test-TokenPrivilege -Name SeRestorePrivilege",
            "HasSeTakeOwnership": "Test-TokenPrivilege -Name SeTakeOwnershipPrivilege",
            "HasSeBackup": "Test-TokenPrivilege -Name SeBackupPrivilege",
            "HasSeSecurity": "Test-TokenPrivilege -Name SeSecurityPrivilege",
            "HasSeShutdown": "Test-TokenPrivilege -Name SeShutdownPrivilege",
            "HasSeSystemEnvironment": "Test-TokenPrivilege -Name SeSystemEnvironmentPrivilege",
            "HasSeTrustedCredManAccess": "Test-TokenPrivilege -Name SeTrustedCredManAccessPrivilege",
            "HasSeAudit": "Test-TokenPrivilege -Name SeAuditPrivilege",
            "HasSeLockMemory": "Test-TokenPrivilege -Name SeLockMemoryPrivilege",
            "HasSeCreatePagefile": "Test-TokenPrivilege -Name SeCreatePagefilePrivilege",
            "DotNet48Present": "Test-DotNetRuntime -MinRelease 528040",
        },
        "components": components,
        "assets": assets,
        "coverage": {
            "cookbookFiles": len(list((ROOT / "cookbook").rglob("*"))),
            "componentCount": len(components),
            "assetCount": len(assets),
        },
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {OUT}: {len(components)} components, {len(assets)} assets")


if __name__ == "__main__":
    main()