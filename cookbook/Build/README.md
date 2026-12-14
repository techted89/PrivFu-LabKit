# Cookbook Build Resources

This directory contains generated `.csproj` and `.sln` files that enable
compiling the Windows Local Privilege Escalation Cookbook source code with
the .NET SDK (net472 target). The upstream repository only ships source files
without project/solution files, so these are created for convenience.

## Projects

| Project | Type | Source (linked) | Notes |
|---|---|---|---|
| Service1 | Windows Service | `../Lab-Setup-Source-Code/Service 1.cs` | Installer designer linked |
| Service2 | Windows Service | `../Lab-Setup-Source-Code/Service2.cs` | |
| Service3 | Windows Service | `../Lab-Setup-Source-Code/Service3.cs` | |
| Service4 | Windows Service | `../Lab-Setup-Source-Code/Service4.cs` | |
| CustomDotNetApp | Windows Service | `../Lab-Setup-Source-Code/CustomDotNetApp.cs` | |
| NCV | Console | `../Lab-Setup-Source-Code/NCV.cs` | Simple desktop file lister |

## Build

```powershell
.\Build-Cookbook.ps1 -Configuration Release
```

Requires .NET SDK with .NET Framework 4.7.2 targeting pack.
On Linux the reference assemblies package (`Microsoft.NETFramework.ReferenceAssemblies`)
is also required.

Outputs go to `bin/Release/net472/` (or `net472/win-x64` if self-contained).

## Structure

```
Build/
├── Cookbook.sln
├── Build-Cookbook.ps1
├── Service_1.Designer.cs
├── Service1.ProjectInstaller.cs
├── Service1.Program.cs
├── Service1.csproj
├── Service2.Designer.cs
├── Service2.ProjectInstaller.cs
├── Service2.Program.cs
├── Service2.csproj
├── Service3.Designer.cs
├── Service3.ProjectInstaller.cs
├── Service3.Program.cs
├── Service3.csproj
├── Service4.Designer.cs
├── Service4.ProjectInstaller.cs
├── Service4.Program.cs
├── Service4.csproj
├── CustomDotNetApp.Designer.cs
├── CustomDotNetApp.ProjectInstaller.cs
├── CustomDotNetApp.Program.cs
├── CustomDotNetApp.csproj
├── NCV.csproj
└── README.md
```

All source files are linked (`<Compile Include="..\..\..\..\Windows-Local-...">`)
so changes in the original repository are picked up automatically.

## Notes

- The installer designer files (`ProjectInstaller.Service*.Designer.cs`) are also
  linked and provide the `RunInstaller(true)` metadata.
- The `ServiceName` in each designer matches the name used in the lab setup scripts.
- This is a developer convenience; the upstream binaries in `Lab-Setup-Binary/`
  remain the canonical pre-built artefacts.