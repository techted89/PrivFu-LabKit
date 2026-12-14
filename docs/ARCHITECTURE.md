# PrivFu-LabKit Architecture

## Purpose

PrivFu-LabKit unifies two assets:

1. **PrivFu** — 48 build targets (42 runnable .NET exes, 3 native/helper DLLs,
   2 COM-interop compile-only exes, and 1 unbuilt kernel driver).
2. **Windows Local Privilege Escalation Cookbook** — 15 documented techniques,
   17 lab setup scripts, 17 source files, 7 lab binaries, 164 images, plus
   integration notes for two additional scenarios.

The LabKit layer adds organization, verification, read-only scanning, per-component
and collective runbooks, prerequisite checking/installation, and a TUI.

## Layers

```
┌──────────────────────────────────────────────────────────────┐
│ TUI / Orchestrator          tui/LabKit-TUI.ps1                │
│  - menu, confirmations, logging                              │
│  - -AutoScan for hands-off scan                               │
│  - status banner (latest scan/selection/runbook)              │
│  - EXECUTE / LAB SETUP gates                                  │
└───────────────────────────────┬──────────────────────────────┘
                                │ calls
┌───────────────────────────────▼──────────────────────────────┐
│ Automation                  bin/windows-x64/*.ps1             │
│  PrivFu-Automation.ps1      inventory/selection/plan/run      │
│  Cookbook-Automation.ps1    import/list/resources/verify/run  │
│  Invoke-LabOrchestrator.ps1 unified component runner          │
└───────────────────────────────┬──────────────────────────────┘
                                │
        ┌───────────────────────┴────────────────────────┐
        ▼                                                ▼
┌──────────────────────────────┐          ┌──────────────────────────────┐
│ PrivFu assets                │          │ Cookbook assets              │
│ bin/windows-x64/PoCs         │          │ cookbook/Notes               │
│ bin/.../CompileOnly          │          │ cookbook/Scripts             │
│ bin/.../Libraries            │          │ cookbook/Source              │
│ bin/{linux,arm64}            │          │ cookbook/Binaries            │
│ bin/tools/{fixed,extra,build}│          │ cookbook/Pictures            │
└──────────────────────────────┘          │ cookbook/Build               │
                                          │ cookbook/fixed, Extra        │
                                          └──────────────────────────────┘

┌──────────────────────────────────────────────────────────────┐
│ Scanner / Verifier           System/LabKit-Scan.ps1           │
│                             System/Verify-LabKit.ps1          │
│  read-only telemetry, tool inventory, JSON/CSV/MD reports     │
└──────────────────────────────────────────────────────────────┘

┌──────────────────────────────────────────────────────────────┐
│ Prerequisites               bin/tools/build/*.ps1             │
│  Test-LabPrerequisites.ps1  read-only check (CI-friendly)     │
│  Install-LabPrerequisites.ps1 dry-run / live install          │
│  LabPrerequisite.ps1        shared detection/install library  │
│  dependency-manifest.json   15 components with metadata       │
└──────────────────────────────────────────────────────────────┘

┌──────────────────────────────────────────────────────────────┐
│ Build                        bin/tools/build/Build-Cookbook.ps1│
│  dotnet build all cookbook/Build/*.csproj                     │
│  stages to cookbook/Build/out/<Config>/                       │
│  overrides version=N/A env quirk on Linux                     │
│  prints notice: Linux builds = net472 IL only, not Windows test│
└──────────────────────────────────────────────────────────────┘
```

## Component Automation

### PrivFu

- `PrivFu-Automation.ps1 -Command targets` — inventory from `tools.json`.
- `-Command select` — create a selection JSON from filters/tools.
- `-Command plan` — generate a PowerShell runbook (dry-run semantics).
- `-Command run` — execute only with `-Execute -Yes`; dry-run otherwise.
- `-Command workflow` — built-in discovery/help/plan/custom workflow.
- Compile-only COM-stub tools are skipped unless explicitly included; the
  `TaskSchedulerStub.dll` companion is paired in `CompileOnly/`.
- Native DLLs are not console-executed; they are documented/loaded under the
  appropriate debugger/host.

### Cookbook

- `Cookbook-Automation.ps1 -Action import` — parse notes/scripts/source/binaries,
  generate JSON/Markdown inventories, runbook, report, and fixed scripts.
- `-Action list` / `resources` — inspect techniques/files/issues.
- `-Action verify` — checksums, PowerShell syntax, JSON, runbook, high issues.
- `-Action plan` — generate `cookbook-runbook.ps1` (dry-run by default).
- `-Action run` — execute the generated runbook only with `-Execute -Yes`; setup
  scripts that restart are skipped unless `-AllowRestart`; exploitation needs
  `-Exploit`.

### Orchestrator (Unified)

`Invoke-LabOrchestrator.ps1` loads `automation/component-registry.json` and:
- Validates unique IDs and `(Subsystem, Intent, Route)` signatures.
- Enforces artifact existence for `Runnable` components.
- Evaluates preconditions against one shared `$HostContext`.
- Filters by `safeReadOnly` (default) or `-IncludeLabSetup`.
- Dry-runs by default; `-Execute` enables live execution.
- Alternative routes: keeps highest-priority, skips others as `Skipped`.
- Logs JSONL to `automation/logs/orchestrator-<timestamp>.jsonl`.

### Prerequisites

- `Test-LabPrerequisites.ps1` — read-only check; consumes `dependency-manifest.json`.
  Exits 0 if all required satisfied; 1 if required missing/outdated; 2 if
  `-RequireWindows` on non-Windows. Supports `-Json -Out` for CI.
- `Install-LabPrerequisites.ps1` — dry-run default; `-Install` for live actions.
  Requires Windows, elevation. Supports `-OfflinePath` (air-gap) and
  `-AllowDownload` (official Microsoft URLs). Supports `-WhatIf`.
- `dependency-manifest.json` — 15 components with detection, installation,
  verification, and safety metadata. Links to `docs/OPERATIONS.md` and
  `docs/ARCHITECTURE.md` for authoritative requirements.

### Scanner

`System/LabKit-Scan.ps1` collects host context and read-only findings:
- OS/build/architecture, user, admin, PowerShell version
- AlwaysInstallElevated
- unquoted services / writable service binaries
- writable autorun targets / startup folders
- Winlogon auto-logon
- Credential Manager indicators
- PowerShell history secrets
- unattend/answer files
- writable PATH directories
- enabled high-value privileges
- available tool inventory

Outputs `scan.json`, `scan.md`, `findings.csv`. It does not exploit or modify.

### Verifier

`System/Verify-LabKit.ps1` checks required files, non-zero sizes, PS syntax,
PoC sections, compile-only pairs, checksums, and known exceptions. Writes a
Markdown report under `automation/logs/`.

## Data Flow

1. **Scan** (read-only) → `automation/scans/<ts>/scan.json|md|csv`
2. **Select** components/techniques → `automation/selections/*.json`
3. **Plan** → `automation/runbooks/*.ps1` + cookbook runbook
4. **Execute** (optional, explicit) → logs under `automation/logs/`
5. **Verify** → `automation/logs/verification-*.md`
6. **Prerequisites** (read-only/dry-run/live) → `automation/prereqs/*.json` (optional)
7. **Build** → `cookbook/Build/out/<Config>/` (18 files/project: exe/config/pdb)

## Safety Model

- Scan/plan/import/verify/build/prerequisites check are non-destructive or build-only.
- Execution requires explicit opt-in and TUI `EXECUTE` confirmation.
- Non-safe/lab-setup components additionally require `LAB SETUP` (TUI) or
  `-IncludeLabSetup` (orchestrator).
- Restarting setup scripts are skipped unless explicitly allowed.
- Fixed scripts are preferred for known broken/hardcoded resources.
- Prerequisite install requires `-Install`, elevation, Windows, and
  `-OfflinePath` or `-AllowDownload`.
- All artifacts remain under `PrivFu-LabKit`; original repo paths are preserved.

## Build/Deploy Notes

- Windows x64: run `PrivFu-Automation.ps1`, `Cookbook-Automation.ps1`, TUI,
  scanner, and PoCs on Windows with .NET Framework 4.5.2/4.7.2/4.8 as required.
- ARM64: `privfuctl-arm64.exe` is the Go front end; PoCs are x64 and require
  emulation/WoW64 or a x64 host.
- Linux: `privfuctl-linux` supports listing/planning and Mono smoke tests;
  Windows PEs are not executed directly. Prerequisite check reports
  `NotApplicable` for Windows-only components. Build produces net472 IL only
  (not a Windows runtime test).
- Build Cookbook projects with .NET SDK 8.0.x + net472 targeting pack (and
  reference assemblies on Linux, auto-resolved by SDK).
- The `version=N/A` environment variable quirk (NuGet/MSBuild) is handled by
  `Build-Cookbook.ps1` automatically on non-Windows.