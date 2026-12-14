# PrivFu-LabKit Link Audit

This records the pre-integration inventory and the status of each source
component/resource in `/root/privTokenCompile/PrivFu` and the Cookbook repo.
The original trees remain intact; the LabKit copies/wrappers are generated.

## Baseline Inventory

| Path | Files | Notes |
|---|---:|---|
| PrivFu root | 48 build projects | 47 built, 1 not built (`PrivManDrv.sys`) |
| `privfuctl` (Go) | 1 tool | `privfuctl.exe`, `-arm64.exe`, `privfuctl-linux` |
| PoC executables | 42 .NET exes | grouped by section |
| Compile-only COM stubs | 2 exes | `NamedPipeImpersonation.exe`, `SystemTaskExec.exe` |
| Helper/extension DLLs | 3 | `HijackShellLib.dll`, `DesktopShellLib.dll`, `PrivEditor.dll` |
| Cookbook notes | 15 | upstream |
| Cookbook scripts | 17 | upstream + generated |
| Cookbook source | 17 | upstream + generated |
| Cookbook binaries | 9 | 8 executables/jar + checksum + compat copy |
| Cookbook images | 164 | copied to `cookbook/Pictures` |
| Links / references | 94 | markdown and script links audited |
| Build helpers | 1 | `Build-Cookbook.ps1` + prerequisites tooling |
| Prerequisite manifests | 1 | `automation/dependency-manifest.json` (15 components) |

## Mapped Binaries

### PrivFu PoC sections (`bin/windows-x64/PoCs`)

| Section | Count | Purpose |
|---|---:|---|
| ArtsOfGetSystem | 6 | token/elevation/process/sid/helpers |
| KernelWritePoCs | 10 | patch/write primitives |
| PowerOfTcb | 5 | TCB/Tcb privileges |
| PrivilegedOperations | 13 | SeBackup/SeImpersonate/SeDebug/etc. |
| TokenDump | 2 | dump/extract token data |
| PrivMan | 1 | token manipulation |
| S4uDelegator | 1 | S4U delegation |
| SwitchPriv | 1 | token switching |
| TokenAssignor | 1 | token assignment |
| TrustExec | 1 | trusted execution |
| UserRightsUtil | 1 | user rights utilities |
| **Total runnable .NET** | **42** | |

`bin/windows-x64/CompileOnly/`:

| File | Pair | Status |
|---|---|---|
| `NamedPipeImpersonation.exe` | `TaskSchedulerStub.dll` | COM-interop stub; needs stub build |
| `SystemTaskExec.exe` | `TaskSchedulerStub.dll` | COM-interop stub; needs stub build |

`bin/windows-x64/Libraries/`:

| File | Use |
|---|---|
| `HijackShellLib.dll` | shell hijack helper |
| `DesktopShellLib.dll` | desktop shell helper |
| `PrivEditor.dll` | WinDbg extension (load under WinDbg) |
| `TaskSchedulerStub.dll` | compile-only COM stub companion |

Front ends: `privfuctl.exe` (x64), `privfuctl-arm64.exe`, `privfuctl-linux`.

## Cookbook Mapped Assets

- `Notes/` → 15 notes, 15 techniques (one note has 16 sections/sections).
- `Scripts/` → 17 setup scripts (15 upstream + 2 fixed/integration).
- `Source/` → 17 source files (15 upstream + 2 generated/integration).
- `Binaries/` → 9 files: `Checksum-Binaries.txt`, `CustomDotNetApp.exe`,
  `CustomJavaApp.jar`, `NCV_ADM64.exe`, `NCV_AMD64.exe` (compatibility copy),
  `Service 1.exe`, `Service2.exe`, `Service3.exe`, `Service4.exe`.
- `Pictures/` → 164 images.
- `Added-Notes/DllHijacking.md` → DllHijacking technique, image-only proof.
- `Added-Notes/StoredCredentialsWinlogon.md` → Winlogon credential technique.

## Integration Additions

- `bin/windows-x64/PrivFu-Automation.ps1` / `Cookbook-Automation.ps1`.
- `bin/tools/fixed/` — 5 patched scripts:
  `StoredCredentialsRunas.ps1`, `EnableLocalAdmin.ps1`,
  `StoredCredentialsWinlogon.ps1`, `TurnOffAV.ps1`,
  `UnquotedServicePath.ps1`.
- `bin/tools/extra/PrivescEnum.ps1` — read-only enumeration/help.
- `bin/tools/build/Build-Cookbook.ps1` — generated .csproj/sln build helper.
- `bin/tools/build/Test-LabPrerequisites.ps1` — read-only prerequisite checker.
- `bin/tools/build/Install-LabPrerequisites.ps1` — dry-run / live installer.
- `bin/tools/prereqs/LabPrerequisite.ps1` — shared detection/install library.
- `automation/dependency-manifest.json` — 15 components with metadata.
- `automation/tools.json`, `jobs.example.json`, `priv2admin-playbooks.*` —
  inventory and third-party integration.
- `System/LabKit-Scan.ps1`, `System/Verify-LabKit.ps1`,
  `tui/LabKit-TUI.ps1`.

## Missing / Broken Items

| Item | Status | Note |
|---|---|---|
| `PrivManDrv.sys` | Not built | Requires Windows/WDK kernel-driver build; documented exception |
| `NamedPipeImpersonation.exe` / `SystemTaskExec.exe` runtime | Stub only | Need `TaskSchedulerStub.dll` and COM interop build; compile-only |
| `PrivEditor.dll` | WinDbg extension | Not a console app; load under WinDbg |
| `NCV_AMD64.exe` vs `NCV_ADM64.exe` | Compatibility copy added | Upstream checksum and script disagree; copy has identical MD5 |
| `LogonAutostartExecutionRegistryRunKeys.ps1` hardcoded path | Known upstream issue | Fixed copy in `cookbook/fixed` / `bin/tools/fixed` |
| `StoredCredentialsWinlogon` hardcoded path | Known upstream issue | Fixed copy in `cookbook/fixed` |
| `TurnOffAV` | Known upstream issue | Fixed copy in `cookbook/fixed` |
| `UnquotedServicePath` hardcoded path | Known upstream issue | Fixed copy in `cookbook/fixed` |
| `DllHijacking` | Image-only | No executable PoC in the original resource |
| Winlogon auto-logon | Unreferenced by upstream | Added via enumeration/integration |

## External Links / Resources

The original repo contains external URLs for binaries, scripts, and references.
They were not downloaded into the LabKit unless already present. The TUI and
scanner discover tools on PATH/lab directories rather than assuming network
availability. `bin/tools/tools.json` and `automation/help/` record the PrivFu
tool surface; third-party integrations (`Priv2Admin`, etc.) are documented as
optional/manual where they require external tooling.

## Verification

Run:

```powershell
.\System\Verify-LabKit.ps1
```

Expected: 52 OK items, 0 issues (after docs/checksum compatibility are present),
with a report under `automation/logs/`. Known optional exceptions (`PrivManDrv.sys`,
COM stubs) are noted in the report as documented gaps rather than failures.

## Integrity

`cookbook/Binaries/Checksum-Binaries.txt` is retained. The added
`NCV_AMD64.exe` copy is byte-identical to `NCV_ADM64.exe` (MD5
`21a208e615c77d2ca3b2c16c86851a0f`), so the checksum entry remains valid.