# PrivFu-LabKit Operations Guide

## 1. Requirements

- Windows x64 for full PoC execution and scanner coverage.
- Windows PowerShell 5.1 or PowerShell 7+.
- .NET Framework 4.5.2+ (most PoCs); .NET SDK + net472 targeting pack to rebuild Cookbook projects.
- Linux optional: `privfuctl-linux`, PowerShell 7+, and .NET/Mono for smoke tests.
- Optional security tools (SharpUp, PowerUp, BeRoot, PrivescCheck, winPEAS,
  PrintSpoofer, Impacket, NetExec) are detected by the scanner; they are not bundled.

## 2. First Run

```powershell
cd PrivFu-LabKit

# Verify the tree
.\System\Verify-LabKit.ps1

# Read-only scan
.\tui\LabKit-TUI.ps1 -AutoScan

# TUI
.\tui\LabKit-TUI.ps1
```

Expected TUI auto-scan output: banner, scanner command, scan summary, report path,
exit 0. If `PrivManDrv.sys` is absent, that is a documented exception, not a failure.

## 3. Scan

Manual:

```powershell
.\System\LabKit-Scan.ps1 -OutDir .\automation\scans\lab01
```

Options:
- `-OutDir` report directory (created if missing)
- `-NoTools` skip tool inventory
- `-ComputerName` remote scan (requires WinRM/PSRemoting and read-only access)

Outputs:
- `scan.json` — host + findings + tools
- `scan.md` — human-readable report
- `findings.csv` — tabular findings

Findings include:
`AlwaysInstallElevated`, `UnquotedServicePath`, `WritableServiceBinary`,
`WritableAutorun`, `WritableStartupFolder`, `WinlogonAutoLogon`,
`CredentialManager`, `PowerShellHistory`, `UnattendedInstallFile`, `WritablePATH`,
`EnabledPrivilege`, `Writable*`, and `RemoteScan` when `-ComputerName` succeeds.

The scanner is read-only. It does not execute exploits, start services, or modify
registry/filesystem state.

## 4. Component Selection

PrivFu inventory:

```powershell
.\bin\windows-x64\PrivFu-Automation.ps1 -Root ..\PrivFu -Command targets
```

Select and save:

```powershell
.\bin\windows-x64\PrivFu-Automation.ps1 -Root ..\PrivFu -Command select `
  -Tool PrintSpoofer,TokenDump -Out .\automation\selections\sel.json
```

Cookbook techniques are available after import:

```powershell
.\bin\windows-x64\Cookbook-Automation.ps1 -Action list -Root .\cookbook -Out .\cookbook
```

TUI selection:
- Option 3: comma-separated PrivFu tool names, or `A` for all runnable.
- Option 4: comma-separated Cookbook technique ids, or `A` for all.
- Selections are written to `automation/selections/`.

## 5. Runbooks / Plans

Generate from the latest selection:

```powershell
.\bin\windows-x64\PrivFu-Automation.ps1 -Root ..\PrivFu -Command plan `
  -Selection .\automation\selections\sel.json -Out .\automation\runbooks\plan.ps1
```

Cookbook runbook:

```powershell
.\bin\windows-x64\Cookbook-Automation.ps1 -Action plan -Root .\cookbook -Out .\automation\runbooks
```

Runbooks are dry-run previews. Inspect commands, prerequisites, and impact before
execution. Do not run generated commands on production or unauthorized systems.

## 6. Execution

PrivFu live execution:

```powershell
.\bin\windows-x64\PrivFu-Automation.ps1 -Root ..\PrivFu -Command run `
  -Selection .\automation\selections\sel.json -Execute -Yes -ContinueOnError
```

TUI execute:
1. Select option 5 to generate a runbook.
2. Select option 6.
3. Review the selection.
4. Type exactly `EXECUTE`.
5. The script invokes the PrivFu run command; live actions are then executed.

Without `-Execute -Yes`, the PrivFu runner stays in dry-run mode. Cookbook
execution likewise requires `-Execute -Yes` and `-Exploit` for exploit scenarios;
setup scripts can restart the host unless `-NoRestart`/skip logic applies.

## 7. Cookbook Import / Verify / Build

```powershell
# Import/regenerate inventories and fixed scripts
.\bin\windows-x64\Cookbook-Automation.ps1 -Action import -Root .\cookbook -Out .\cookbook

# Verify
.\bin\windows-x64\Cookbook-Automation.ps1 -Action verify -Root .\cookbook -Out .\cookbook

# Build generated projects
.\bin\tools\build\Build-Cookbook.ps1 -Configuration Release
```

`Build-Cookbook.ps1` uses generated `.csproj`/`.sln` files under
`cookbook/Build`. It builds projects, copies binaries, and runs checksum
validation. It does not execute PoCs.

## 8. Logs and Reports

- `automation/scans/<timestamp>/` — scan JSON/MD/CSV
- `automation/runbooks/` — generated plans
- `automation/selections/` — saved selections
- `automation/logs/` — TUI/scan/verification logs
- `automation/logs/verification-<timestamp>.md` — tree verification report
- TUI log: `automation/logs/tui-<timestamp>.log`

Exit codes are generally `0` for success/verification-with-known-exceptions,
non-zero for missing critical files or syntax errors. Verify script exits `1` if
issues are found.

## 9. Troubleshooting

| Symptom | Check |
|---|---|
| Scanner reports 0 findings on Windows | Run elevated? Tools not installed? `whoami /priv` path? Check `scan.json` |
| `PrivFu-Automation.ps1` cannot find `tools.json` | Pass `-Root /path/to/PrivFu`; TUI passes its sibling `PrivFu` |
| `Cookbook-Automation.ps1` cannot find playbooks | Pass `-Root` pointing at the Cookbook dir with `cookbook-playbooks.json` |
| Build fails with missing reference assemblies | Install .NET SDK targeting pack / Windows SDK; on Linux install reference assemblies |
| COM stub exes fail | Pair with `TaskSchedulerStub.dll`; rebuild with COM interop stub |
| `PrivEditor.dll` won't load | It is a WinDbg extension; load in WinDbg |
| `NCV_AMD64.exe` missing | Compatibility copy added in `cookbook/Binaries`; original is `NCV_ADM64.exe` |
| TUI `Get-PrivFuTargets` empty | Ensure `bin/windows-x64/PrivFu-Automation.ps1` and `PrivFu/artifacts/AllInOne/tools.json` exist |
| Remote scan fails | WinRM/PSRemoting enabled, credentials/permissions, network path |

## 10. Safety

- Use disposable VMs/isolates; snapshots before setup.
- Do not run `TurnOffAV.ps1` outside a lab.
- Prefer `fixed/` scripts with patched paths and `-NoRestart` where supported.
- Review runbooks before `EXECUTE`.
- Respect authorization boundaries; these tools can escalate privileges.