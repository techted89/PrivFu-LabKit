# PrivFu + Cookbook LabKit

A consolidated, execution-ready lab toolkit for the **PrivFu** Windows
privilege-escalation PoC collection and the **Windows Local Privilege Escalation
Cookbook**. It provides organized binaries, a deduplicated component registry,
safe read-only scanning, per-component and collective runbooks, a dependency-free
TUI, and build resources.

> **Safety:** These are Windows privilege-escalation/research tools. Run only in
> a lab you own or are authorized to test. Scanning, registry auditing, plan
> generation, Cookbook import/verify/build, and prerequisite checks are read-only.
> Live execution requires explicit opt-in flags and confirmation; lab setup/mutation
> components additionally require `-IncludeLabSetup` (orchestrator) or the TUI
> `LAB SETUP` gate.

---

## 1. Purpose & Scope

PrivFu-LabKit is a single workflow for:

- auditing Windows host configuration and privilege/token posture read-only;
- organizing PrivFu PoCs and Cookbook setup/source/binary resources into a
  predictable layout;
- registering each component by **Subsystem :: Intent :: Route** so identical
  logic is merged while distinct OS mechanisms remain separately usable;
- filtering components against one shared host context and preconditions;
- dry-running selected components by default, with explicit live execution;
- validating the registry, artifacts, Cookbook coverage, and build targets before
  commits or runs;
- checking and installing Windows build/runtime prerequisites (dry-run by default,
  explicit install with `-OfflinePath` or `-AllowDownload`).

In scope: Windows x64 privilege/escalation research, lab setup, enumeration,
build orchestration, and documentation/reference assets.

Out of scope: production exploitation, stealth/persistence beyond the documented
lab techniques, and unattended execution against unauthorized systems.

---

## 2. Directory Map

```text
PrivFu-LabKit/
├── README.md
├── .gitignore
├── bin/
│   ├── windows-x64/
│   │   ├── privfuctl.exe
│   │   ├── PrivFu-Automation.ps1
│   │   ├── Cookbook-Automation.ps1
│   │   ├── Invoke-LabOrchestrator.ps1
│   │   ├── PoCs/<Section>/*.exe        # 42 runnable PoCs + COM stubs grouped by section
│   │   ├── CompileOnly/                # COM-interop stub exes + TaskSchedulerStub.dll
│   │   └── Libraries/                  # HijackShellLib, DesktopShellLib, PrivEditor, TaskSchedulerStub
│   ├── windows-arm64/privfuctl-arm64.exe
│   ├── linux/privfuctl-linux
│   └── tools/
│       ├── core/LabKit.Common.ps1      # shared context/helper library
│       ├── fixed/                      # canonical patched lab scripts
│       ├── extra/PrivescEnum.ps1
│       ├── build/                      # Build-Cookbook.ps1 + registry generator + prerequisites
│       │   ├── Build-Cookbook.ps1
│       │   ├── Generate-ComponentRegistry.py
│       │   ├── Test-LabPrerequisites.ps1
│       │   ├── Install-LabPrerequisites.ps1
│       │   └── LabPrerequisite.ps1
│       ├── help/                       # PrivFu help text
│       └── tools.json
├── cookbook/
│   ├── Notes/                          # 15 upstream notes
│   ├── Scripts/                        # 17 setup scripts (5 deprecated upstream aliases)
│   ├── Source/                         # 17 source files
│   ├── Binaries/                       # lab binaries + checksums
│   ├── Pictures/                       # 164 reference images
│   ├── Added-Notes/                    # DllHijacking.md, StoredCredentialsWinlogon.md
│   ├── Build/                          # generated .csproj/.sln + build helper
│   ├── fixed/                          # patched copies
│   ├── Extra/                          # PrivescEnum.ps1
│   └── generated inventories/runbook/report
├── automation/
│   ├── component-registry.json         # 84 components + 274 assets
│   ├── component-actions.json          # component action manifest
│   ├── tools.json                      # PrivFu inventory
│   ├── dependency-manifest.json        # 15 prerequisite components (6 required)
│   ├── selections/                     # saved profiles
│   ├── runbooks/                       # generated plans (runtime/ignored)
│   ├── scans/                          # JSON/CSV/MD reports (runtime/ignored)
│   ├── logs/                           # execution/scan/verification logs (runtime/ignored)
│   └── help/                           # PrivFu help text
├── tui/LabKit-TUI.ps1
├── System/LabKit-Scan.ps1
├── System/Verify-LabKit.ps1
└── docs/
    ├── ARCHITECTURE.md
    ├── LINK-AUDIT.md
    └── OPERATIONS.md
```

Runtime outputs (`automation/logs/*`, `automation/scans/*`,
`automation/runbooks/*`, `cookbook/Build/out/*`) are ignored by Git unless a
sanitized sample is intentionally committed. `.gitkeep` files keep the directories
present.

---

## 3. Quick Start & Safety Defaults

### Windows

```powershell
cd PrivFu-LabKit

# 1) Registry integrity / artifact readiness audit (read-only, fails on duplicates)
pwsh -NoProfile -File .\bin\windows-x64\Invoke-LabOrchestrator.ps1 -AuditRegistryOnly

# 2) List components and readiness
pwsh -NoProfile -File .\bin\windows-x64\Invoke-LabOrchestrator.ps1 -List

# 3) Dry-run safe components (default)
pwsh -NoProfile -File .\bin\windows-x64\Invoke-LabOrchestrator.ps1

# 4) Read-only host scan
.\tui\LabKit-TUI.ps1 -AutoScan
# or
.\System\LabKit-Scan.ps1 -OutDir .\automation\scans\lab01

# 5) Prerequisite check (read-only)
pwsh -NoProfile -File .\bin\tools\build\Test-LabPrerequisites.ps1
# Dry-run install plan
pwsh -NoProfile -File .\bin\tools\build\Install-LabPrerequisites.ps1 -DryRun
# Live install (elevated, Windows, supply offline installers via -OfflinePath)
pwsh -NoProfile -File .\bin\tools\build\Install-LabPrerequisites.ps1 -Install -OfflinePath C:\LabInstallers

# 6) Build Cookbook projects (read-only build, no execution)
pwsh -NoProfile -File .\bin\tools\build\Build-Cookbook.ps1 -Configuration Release

# 7) Interactive TUI
.\tui\LabKit-TUI.ps1
```

### Dry-run vs confirmed execution

- Default orchestrator mode: **dry-run** for selected safe-read-only components.
- Live execution: `-Execute`.
- Non-safe/lab-setup components: `-Execute -IncludeLabSetup`.
- TUI execute: review selection, type `EXECUTE`; type `LAB SETUP` if non-safe
  components are included.
- Cookbook import/verify is read-only/generation; build is build-only and does
  not execute generated payloads.
- Prerequisites: check is read-only; install requires `-Install` plus elevation,
  Windows, and `-OfflinePath` or `-AllowDownload`.

```powershell
# Dry-run selected components
pwsh -NoProfile -File .\bin\windows-x64\Invoke-LabOrchestrator.ps1 `
    -ComponentIds cb-unquoted-service-fixed,privfu-printspoofer

# Live lab-setup execution (explicit; isolated VM only)
pwsh -NoProfile -File .\bin\windows-x64\Invoke-LabOrchestrator.ps1 `
    -ComponentIds cb-unquoted-service-fixed -Execute -IncludeLabSetup
```

### Linux

PoCs are Windows PE binaries and are not executed directly on Linux.
`privfuctl-linux` supports listing/planning; the scanner/TUI are designed for
Windows targets. Linux can run registry generation/audit, partial tooling,
and prerequisite checks (reporting NotApplicable for Windows-only components).

```bash
./bin/linux/privfuctl-linux list
pwsh -NoProfile -File ./bin/tools/build/Test-LabPrerequisites.ps1
pwsh -NoProfile -File ./bin/tools/build/Build-Cookbook.ps1 -Configuration Release
```

---

## 4. Component & Route Model

Every registry entry is a **Capability Contract**:

- **Subsystem** — Windows boundary (TokenManipulation, ServiceControl,
  RegistryAutorun, FileSystemACL, ScheduledTasks, InstallerPolicy, DLLSearchOrder,
  CredentialStorage, Build, Documentation, etc.).
- **Intent** — the end-state objective (e.g., `GetSystemViaPrintSpoofer`,
  `PermitWeakServiceDacl`, `ProvisionUnquotedServicePath`).
- **Route** — the specific API/binary/configuration primitive
  (e.g., `NamedPipeServiceTask`, `ServiceSddlPermitWriteDacl`,
  `ScCreateUnquotedBinaryPath`, `DotNetBuild`).

Rules enforced by `Invoke-LabOrchestrator.ps1`:

1. Unique component IDs.
2. Unique `(Subsystem, Intent, Route)` signatures. Exact collisions are hard
   errors; merge logic and record aliases under `replacesDuplicates`.
3. Same intent with a different route is allowed and may use
   `alternativeGroup` + `priority` so the runner keeps one route and explicitly
   skips the others as `Skipped`.
4. Artifacts/build projects must exist and be non-zero for `Runnable` components;
   `BuildRequired`/`ReferenceOnly` states are explicit.
5. Cookbook coverage is checked: every real cookbook file must be referenced by a
   component or asset.
6. Preconditions are evaluated against one shared `$HostContext`; missing
   preconditions skip rather than fail the whole run.

Shared helpers live in `bin/tools/core/LabKit.Common.ps1`
(`Get-SharedHostContext`, `Test-TokenPrivilege`, `Test-PathWritable`,
`Get-ServiceImagePaths`, `Test-ServiceAcl`, etc.) so individual scripts do not
re-implement elevation/privilege/ACL discovery.

### Current registry shape

- 84 components: 51 PrivFu, 30 Cookbook, 3 LabKit.
- 274 assets (notes, sources, build files, binaries, images, generated outputs,
  deprecated/aliased copies).
- 42 runnable PrivFu exes, 2 COM compile-only stubs, 3 helper/DbgEng libraries,
  1 unbuilt driver exception, 3 front ends.
- 17 Cookbook script components (12 upstream + 5 canonical fixed replacements),
  5 reference-only technique components, 5 build projects, build script,
  enumerator, common helper library, picture library, and documentation library.

---

## 5. Prerequisites & Build

The `bin/tools/build/` directory contains the build and prerequisite tooling:

| Script | Purpose |
|--------|---------|
| `Build-Cookbook.ps1` | Builds all `cookbook/Build/*.csproj` projects via `dotnet build`, stages outputs to `cookbook/Build/out/<Config>/`, overrides the `version=N/A` environment quirk on Linux, prints a notice that Linux builds produce net472 IL only (not a Windows runtime test). |
| `Test-LabPrerequisites.ps1` | Read-only prerequisite checker. Consumes `automation/dependency-manifest.json`. Exits 0 if all required satisfied; 1 if required missing/outdated; 2 if `-RequireWindows` on non-Windows. Supports `-Json -Out` for CI. |
| `Install-LabPrerequisites.ps1` | Installer (dry-run default). Use `-Install` to apply. Requires elevation, Windows. Supports `-OfflinePath` (air-gap preferred) and `-AllowDownload` (official Microsoft URLs). Supports `-WhatIf` preview. |
| `LabPrerequisite.ps1` | Shared library for detection/install logic. |
| `Generate-ComponentRegistry.py` | Derives the registry from `tools.json` + Cookbook files and enforces uniqueness. |

### Dependency Manifest

`automation/dependency-manifest.json` defines 15 components:

- **Required (6):** .NET Framework 4.7.2 runtime, .NET Framework 4.7.2 targeting pack, .NET SDK 8.0.x, Windows PowerShell 5.1 (or 7+), Administrator rights + SCM, Windows 10 1809+ / Windows 11.
- **Recommended (3):** VC++ 2015-2022 x64, MinGW-w64 runtime (for PrivEditor.dll), Microsoft.NETFramework.ReferenceAssemblies (non-Windows builds).
- **Optional/Manual (6):** Windows SDK 10, Windows Driver Kit, WinDbg/DbgEng, PowerShell 7, Git, VC++ 2015-2022 x86.

### Build Output

```
cookbook/Build/out/Release/
├── CustomDotNetApp.exe
├── CustomDotNetApp.exe.config
├── NCV.exe
├── NCV.exe.config
├── Service1.exe
├── Service1.exe.config
├── Service2.exe
├── Service2.exe.config
├── Service3.exe
├── Service3.exe.config
├── Service4.exe
├── Service4.exe.config
└── *.pdb (symbols)
```

On Linux, the outputs are net472 IL assemblies; they are not Windows binaries and
are not a Windows runtime test.

---

## 6. Upstream Sources & Attribution

| Resource / Module | Original Creator / Repository | Local Role & Modifications |
|---|---|---|
| PrivFu binaries, PoCs, sources, `PrivEditor`, `PrivMan` | **daem0nc0re** — BSD-3-Clause; local upstream remote `techted89/PrivFu` | Grouped into `bin/windows-x64/PoCs/<Section>/`, `CompileOnly/`, `Libraries/`; registered by route; 42 runnable + 2 COM stubs + 3 helper/DbgEng libraries; driver exception documented |
| Windows Local Privilege Escalation Cookbook notes, scripts, sources, binaries, images | **Nikos Vourdas (nickvourd)** — MIT; `nickvourd/Windows-Local-Privilege-Escalation-Cookbook` | Integrated into `cookbook/`; 15 notes + 2 added notes; 17 scripts; 17 sources; 7 binaries; 164 images; scripts mapped to registry routes; 5 upstream scripts deprecated in favor of patched fixed copies |
| `Invoke-LabOrchestrator.ps1` | Local PrivFu-LabKit implementation | Adds registry validation, unique-route enforcement, shared host context, precondition filtering, dry-run defaults, `-Execute`/`-IncludeLabSetup` gates, alternative-route priority, coverage audit |
| `LabKit-TUI.ps1` | Local PrivFu-LabKit implementation | Menu-driven wrapper: scan, select, plan, execute with `EXECUTE`/`LAB SETUP` gates, Cookbook import/verify/build, tool enumeration, logs/status, prerequisites check/dry-run/install |
| `LabKit.Common.ps1` | Local PrivFu-LabKit implementation | Single shared helper library for host context, privilege checks, ACL/path writability, service image paths, service ACL/SDDL, registry policy state, tool discovery |
| `LabKit-Scan.ps1`, `Verify-LabKit.ps1` | Local PrivFu-LabKit implementation | Read-only host assessment and tree/artifact/checksum verification |
| Fixed scripts (`EnableLocalAdmin`, `StoredCredentialsRunas`, `StoredCredentialsWinlogon`, `TurnOffAV`, `UnquotedServicePath`) | Local patched replacements; upstream scripts by **nickvourd** | Parameterized/patched versions with `-NoRestart` where supported; upstream originals retained as deprecated assets/aliases |
| `Generate-ComponentRegistry.py` | Local PrivFu-LabKit implementation | Derives the registry from `tools.json` + Cookbook files and enforces uniqueness |
| Prerequisite tooling (`Test-LabPrerequisites.ps1`, `Install-LabPrerequisites.ps1`, `LabPrerequisite.ps1`, `dependency-manifest.json`) | Local PrivFu-LabKit implementation | Read-only check, dry-run plan, explicit install with `-OfflinePath`/`-AllowDownload`, Windows-only live actions, 15 components with detection/install/verify/safety metadata |
| External tools referenced by notes/help (Priv2Admin, SharpUp, PowerUp, BeRoot, PrivescCheck, winPEAS, PrintSpoofer, Impacket, NetExec, etc.) | Their respective upstream authors/repos | Not bundled; discovered on PATH/lab directories or documented as optional/manual |

License notes: PrivFu code is BSD-3-Clause (Copyright (c) 2021, daem0nc0re);
Cookbook content is MIT (Copyright (c) 2023 Nikos Vourdas). Local orchestration,
TUI, scanner, verifier, helper library, prerequisite tooling, manifests, and
documentation are original PrivFu-LabKit work. Preserve upstream license/attribution
files when redistributing.

---

## 7. Repository Maintenance & Branching

- `main` — verified scripts, registry, TUI, docs; ready for dry-run/read-only audit.
- `feat/<component-or-route>` — isolate new Cookbook integrations/routes/TUI work.
- Runtime outputs (`logs`, `scans`, `runbooks`, `cookbook/Build/out`) are ignored; commit only
  sanitized samples if needed.
- Pre-commit: run `Invoke-LabOrchestrator.ps1 -AuditRegistryOnly`, inspect
  `git status --ignored`, then stage intentional files only.

```bash
git checkout -b feat/service-acl-route
# update scripts, component-registry.json, docs
pwsh -NoProfile -File ./bin/windows-x64/Invoke-LabOrchestrator.ps1 -AuditRegistryOnly
git status
git add bin/ automation/component-registry.json docs/
git commit -m "feat: add ServiceDaclModificationRoute and validate registry"
git checkout main
git merge --no-ff feat/service-acl-route
git push origin main
```

Baseline tag:

```bash
git tag -a v0.1.0 -m "Baseline PrivFu-LabKit structure, registry, and TUI"
git push origin v0.1.0
```

---

## 8. Known Gaps / Exceptions

- `PrivManDrv.sys` is not built (kernel driver; Windows/WDK required).
- `NamedPipeImpersonation.exe` and `SystemTaskExec.exe` are COM-interop stub
  builds paired with `TaskSchedulerStub.dll`; not runtime-equivalent until rebuilt.
- `PrivEditor.dll` is a WinDbg extension; load under WinDbg, not as a console app.
- `cookbook/Binaries/NCV_AMD64.exe` is a byte-identical compatibility copy of
  `NCV_ADM64.exe` to satisfy the upstream checksum entry; the setup script uses
  `NCV_ADM64.exe`.
- The TUI/scanner are Windows-targeted for full coverage; Linux can run
  `privfuctl-linux`, registry/audit, partial scans, and prerequisite checks
  (reporting NotApplicable for Windows-only components).
- Build on Linux requires the `Microsoft.NETFramework.ReferenceAssemblies` NuGet
  package (auto-resolved by the SDK for net472); the build script prints a notice
  that outputs are net472 IL only, not a Windows runtime test.
- The `version=N/A` environment variable quirk (NuGet/MSBuild) is handled by
  `Build-Cookbook.ps1` automatically on non-Windows.

---

## 9. TUI Flow Summary

```
1) Scan (read-only)          -> automation/scans/<ts>/scan.json|md|csv
2) Show latest scan          -> displays findings from scan.md
3) Select PrivFu components  -> automation/selections/privfu-selection-*.json
4) Select Cookbook techniques-> automation/selections/cookbook-selection-*.json
5) Generate plan/runbook     -> automation/runbooks/privfu-runbook-*.ps1, cookbook-runbook.ps1
6) Execute runbook           -> EXECUTE gate; LAB SETUP gate if non-safe components
7) Cookbook import/verify/b  -> cookbook-playbooks.json, cookbook-runbook.ps1, build
8) Build projects            -> cookbook/Build/out/<Config>/
9) Tools/enumeration         -> lists bin/tools, cookbook/Scripts, fixed helpers
10) Prerequisites            -> check (read-only), dry-run plan, install (live, Windows)
11) Logs/status              -> recent scans, TUI/orchestrator logs, tails
0) Exit
```