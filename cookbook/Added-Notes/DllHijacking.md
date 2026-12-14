# DLL Hijacking — Added Integration Note

> **Status:** image-only in upstream. `Pictures/Dll-Hijacking-Manual-Setup.png`
> and `Pictures/Dll-Hijacking-Manual-Setup-2.png` exist, but upstream has no
> `Notes/DllHijacking.md` and no lab setup script. This note records the
> technique context and a safe manual workflow; it does not claim the screenshots
> were transcribed line-by-line.

## Description

DLL hijacking occurs when a process loads a DLL from a location the attacker can
write to, or from an order-of-search that includes a writable directory. If a
service, scheduled task, or logon process loads a non-absolute DLL path, replacing
that DLL with a malicious one can execute code in the process's security context.
The impact depends on the host process (for example, a SYSTEM service or a
high-integrity process).

## Why it matters

- No executable code needs to be installed if the victim loads a predictable DLL
  from a writable path.
- Often requires a service restart or process restart to load the replacement.
- The exact vulnerable binary/path depends on the host and service configuration;
  enumerate before acting.

## Lab setup (manual)

1. Identify a process/service that loads a DLL from a writable or predictable
   location. Use the upstream screenshots as visual references:
   - `Pictures/Dll-Hijacking-Manual-Setup.png`
   - `Pictures/Dll-Hijacking-Manual-Setup-2.png`
2. Back up the original DLL.
3. Place a benign test DLL (or the intended payload) in the writable location.
4. Restart the dependent process/service.
5. Verify execution in the expected security context.

Because upstream provides no commands, treat this as a manual review task. Do not
run an unverified payload in a production environment.

## Enumeration / review

- Check service and scheduled-task DLL paths and search order.
- Check writable directories in `PATH` and application directories.
- Compare loaded DLL paths with the process's working directory and `PATH`.
- Use ProcMon/Process Explorer or equivalent on a Windows test host.

## Mitigation

- Use absolute DLL paths or known-safe search order.
- Restrict write permissions on application directories and `PATH` entries.
- Install and maintain application control / DLL load protection where available.
- Monitor for DLL replacement and service binary changes.

## References

- `Pictures/Dll-Hijacking-Manual-Setup.png`
- `Pictures/Dll-Hijacking-Manual-Setup-2.png`
- BorderGate Windows Privilege Escalation (DLL Hijacking section)
- Microsoft Windows DLL search order documentation (search "DLL search order")

## Integration status

`Cookbook-Automation.ps1` lists this as `dll-hijacking` with
`documented = false`, `imageOnly = true`, and no executable setup/exploit
commands. Use this note for context and manual review only.