# PrivFu-LabKit Architecture

## Purpose

PrivFu-LabKit unifies two assets:

1. **PrivFu** — 48 build targets (42 runnable .NET exes, 3 native/helper DLLs,
   2 COM-interop compile-only exes, and 1 unbuilt kernel driver).
2. **Windows Local Privilege Escalation Cookbook** — 15 documented techniques,
   17 lab setup scripts, 17 source files, 7 lab binaries, 164 images, plus
   integration notes for two additional scenarios.

The LabKit layer adds organization, verification, read-only scanning, per-component
and collective runbooks, and a TUI.

## Layers

```
┌──────────────────────────────────────────────────────────────┐
│ TUI / Orchestrator          tui/LabKit-TUI.ps1                │
│  - menu, confirmations, logging                              │
│  - -AutoScan for hands-off scan                               │
└───────────────────────────────┬──────────────────────────────┘
                                │ calls
┌───────────────────────────────▼──────────────────────────────┐
│ Automation                  bin/windows-x64/*.ps1             │
│  PrivFu-Automation.ps1      inventory/selection/plan/run      │
│  Cookbook-Automation.ps1    import/list/resources/verify/run  │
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
└─────────────────────────────────────────┘

┌──────────────────────────────────────────────────────────────┐
│ Scanner / Verifier           System/LabKit-Scan.ps1           │
│                             System/Verify-LabKit.ps1          │
│  read-only telemetry, tool inventory, JSON/CSV/MD reports     │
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

## Safety Model

- Scan/plan/import/verify/build are non-destructive or build-only.
- Execution requires explicit opt-in and TUI `EXECUTE` confirmation.
- Restarting setup scripts are skipped unless explicitly allowed.
- Fixed scripts are preferred for known broken/hardcoded resources.
- All artifacts remain under `PrivFu-LabKit`; original repo paths are preserved.

## Build/Deploy Notes

- Windows x64: run `PrivFu-Automation.ps1`, `Cookbook-Automation.ps1`, TUI,
  scanner, and PoCs on Windows with .NET Framework 4.5.2/4.7.2/4.8 as required.
- ARM64: `privfuctl-arm64.exe` is the Go front end; PoCs are x64 and require
  emulation/WoW64 or a x64 host.
- Linux: `privfuctl-linux` supports listing/planning and Mono smoke tests;
  Windows PEs are not executed directly.
- Build Cookbook projects with .NET SDK + net472 targeting pack (and reference
  assemblies on Linux).