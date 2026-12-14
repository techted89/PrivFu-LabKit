<#
.SYNOPSIS
    PrivFu-Automation.ps1 - scan PrivFu PoC sources for CLI variables, list Windows
    targets, create selections, and generate/run automation workflows.

.DESCRIPTION
    Reads the built inventory (artifacts/AllInOne/tools.json) and the repository
    sources to extract each PoC's command-line options, defaults, required
    parameters, environment variables, and native commands/IOCTLs. It then lets
    you select a subset of Windows targets, generate a variable-aware PowerShell
    runbook, and execute that runbook with dry-run-by-default safety gates.

    Commands:
      scan      Build automation/tool-inventory.json and .md
      targets   List available Windows targets (filters: -Section, -Risk, -Tool, -Filter)
      select    Create a selection JSON from inventory criteria
      plan      Generate a PowerShell runbook from a selection
      run       Execute a selection (dry-run unless -Execute)
      workflow  Run built-in discovery/help/plan or a custom workflow JSON
      help      Show this help

    Safety:
      * scan/targets/select/plan never execute tools.
      * run/workflow require -Execute to execute anything; otherwise they dry-run.
      * Compile-only COM-stub tools and the kernel driver are skipped unless
        explicitly included, and the driver is never executed by this tool.
      * Windows PEs are not executed on Linux unless -LinuxMono (Mono smoke test).

.PARAMETER Root
    PrivFu repository root. Defaults to the parent of artifacts/AllInOne.

.PARAMETER Selection
    Path to a selection JSON produced by -Command select.

.PARAMETER Workflow
    A built-in name (discovery|help|plan) or a path to a custom workflow JSON.

.PARAMETER Tool
    Tool name(s) or a comma-separated list for select/targets filters.

.PARAMETER Section
    Component section name(s) for select/targets filters.

.PARAMETER Risk
    Risk level(s) for select/targets filters (low|medium|high).

.PARAMETER RequirePrivilege
    Filter by requirement (none|admin).

.PARAMETER Filter
    Regex matched against tool name and section.

.PARAMETER Arg
    Arguments to apply to every selected target (select).

.PARAMETER Variable
    name=value variables for selection/workflow expansion.

.PARAMETER Execute
    Actually execute targets (run/workflow). Without it, everything is a dry run.

.PARAMETER Yes
    Skip per-target confirmation when -Execute is used.

.PARAMETER ContinueOnError
    Continue after a failed/skipped target instead of stopping.

.PARAMETER IncludeCompileOnly
    Include compile-only COM-stub tools in selection/plan/run.

.PARAMETER IncludeNative
    Include DLL/dbgeng/native entries in selection/plan/run (they are not run as
    console apps; they are documented/skipped).

.PARAMETER LinuxMono
    On Linux, run .NET exes with Mono for smoke tests. Windows targets still
    require Windows for native code.

.PARAMETER AllowMissingRequired
    Permit execution when required options are absent (use with care).

.PARAMETER TimeoutSec
    Per-target timeout in seconds (default 30).

.PARAMETER Out
    Output file: inventory, selection, plan, or results JSON depending on command.

.PARAMETER Json
    Emit machine-readable JSON for targets/run/workflow results.

.PARAMETER Format
    Output format for plan: ps1 (default) or json.

.EXAMPLE
    pwsh -File ./PrivFu-Automation.ps1 -Command scan

.EXAMPLE
    pwsh -File ./PrivFu-Automation.ps1 -Command targets -Section ArtsOfGetSystem -Risk high

.EXAMPLE
    pwsh -File ./PrivFu-Automation.ps1 -Command priv2admin -Action import

.EXAMPLE
    pwsh -File ./PrivFu-Automation.ps1 -Command priv2admin -Action list -MappedOnly

.EXAMPLE
    pwsh -File ./PrivFu-Automation.ps1 -Command priv2admin -Action plan `
        -Out automation/priv2admin-runbook.ps1

.EXAMPLE
    pwsh -File ./PrivFu-Automation.ps1 -Command select -Tool PrintSpoofer,TokenDump,SwitchPriv -Arg -h -Out automation/select-discovery.json

.EXAMPLE
    pwsh -File ./PrivFu-Automation.ps1 -Command plan `
        -Selection automation/select-discovery.json -Out automation/run-discovery.ps1

.EXAMPLE
    pwsh -File ./PrivFu-Automation.ps1 -Command run `
        -Selection automation/select-discovery.json -Execute -Yes -TimeoutSec 15
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet('scan', 'targets', 'select', 'plan', 'run', 'workflow', 'priv2admin', 'help')]
    [string]$Command,

    [string]$Root = '',
    [string]$Selection = '',
    [string]$Workflow = '',
    [string]$Out = '',
    [string[]]$Tool = @(),
    [string[]]$Section = @(),
    [string[]]$Risk = @(),
    [string]$RequirePrivilege = '',
    [string]$Filter = '',
    [string[]]$Arg = @(),
    [string[]]$Variable = @(),
    [switch]$All,
    [switch]$IncludeCompileOnly,
    [switch]$IncludeNative,
    [switch]$Execute,
    [switch]$Yes,
    [switch]$ContinueOnError,
    [switch]$LinuxMono,
    [switch]$AllowMissingRequired,
    [switch]$Json,
    [string]$Action = 'list',
    [string]$Priv2AdminRoot = '',
    [string]$Privilege = '',
    [string]$Impact = '',
    [string]$ToolType = '',
    [switch]$MappedOnly,
    [int]$TimeoutSec = 30,
    [string]$Format = 'ps1'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($Root)) {
    $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}
$Root = (Resolve-Path -LiteralPath $Root).Path
$AutomationDir = Join-Path $Root 'automation'
$InventoryPath = Join-Path $AutomationDir 'tool-inventory.json'
$InventoryMarkdown = Join-Path $AutomationDir 'tool-inventory.md'
$LogsDir = Join-Path $AutomationDir 'logs'
if (-not (Test-Path -LiteralPath $AutomationDir)) {
    New-Item -ItemType Directory -Path $AutomationDir -Force | Out-Null
}
if (-not (Test-Path -LiteralPath $LogsDir)) {
    New-Item -ItemType Directory -Path $LogsDir -Force | Out-Null
}

function Get-PropValue {
    param($Object, [string]$Name, $Default)
    if ($null -ne $Object -and $Object.PSObject.Properties.Name -contains $Name) { return $Object.$Name }
    return $Default
}

function Get-ToolsJson {
    $candidates = @(
        (Join-Path $Root 'artifacts/AllInOne/tools.json'),
        (Join-Path $Root 'automation/tools.json'),
        (Join-Path $Root 'bin/tools/tools.json')
    )
    $p = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $p) { throw "Missing inventory source (looked in: $($candidates -join ', '))" }
    return (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json)
}

function Get-CsprojMap {
    $map = @{}
    Get-ChildItem -Path $Root -Recurse -Filter *.csproj -ErrorAction SilentlyContinue |
        ForEach-Object {
            $base = $_.BaseName
            if (-not $map.ContainsKey($base)) { $map[$base] = New-Object System.Collections.ArrayList }
            [void]$map[$base].Add($_)
        }
    return $map
}

function Get-ProjectForTool {
    param($ToolName, $CsprojMap)
    $cands = @()
    if ($CsprojMap.ContainsKey($ToolName)) { $cands += $CsprojMap[$ToolName] }
    foreach ($k in $CsprojMap.Keys) {
        if ($k -like "$ToolName*" -or $k -like "*$ToolName*") {
            foreach ($c in $CsprojMap[$k]) { $cands += $c }
        }
    }
    $cands = @($cands | Sort-Object -Property { $_.FullName.Length } -Descending)
    foreach ($c in $cands) {
        $cs = Get-ChildItem -LiteralPath $c.DirectoryName -Recurse -Filter *.cs -ErrorAction SilentlyContinue
        if ($cs) { return $c }
    }
    if ($cands.Count -gt 0) { return $cands[0] }
    return $null
}

function Parse-OptionsFromSource {
    param([string]$Source)
    $items = New-Object System.Collections.ArrayList

    $argRx = 'AddArgument\s*\(\s*(?<req>true|false)\s*,\s*"(?<name>[^"]*)"\s*,\s*"(?<desc>(?:[^"\\]|\\.)*)"\s*\)'
    foreach ($m in [regex]::Matches($Source, $argRx)) {
        $line = ($Source.Substring(0, $m.Index) -split "`n").Count
        [void]$items.Add([pscustomobject]@{
            kind = 'argument'; required = ($m.Groups['req'].Value -eq 'true')
            short = $m.Groups['name'].Value; long = ''
            default = $null; description = $m.Groups['desc'].Value; line = $line
        })
    }

    $flagRx = 'AddFlag\s*\(\s*(?<req>true|false)\s*,\s*"(?<brief>[^"]*)"\s*,\s*"(?<full>[^"]*)"\s*,\s*"(?<desc>(?:[^"\\]|\\.)*)"\s*\)'
    foreach ($m in [regex]::Matches($Source, $flagRx)) {
        $line = ($Source.Substring(0, $m.Index) -split "`n").Count
        [void]$items.Add([pscustomobject]@{
            kind = 'flag'; required = ($m.Groups['req'].Value -eq 'true')
            short = $m.Groups['brief'].Value; long = $m.Groups['full'].Value
            default = $null; description = $m.Groups['desc'].Value; line = $line
        })
    }

    $paramRx = 'AddParameter\s*\(\s*(?<req>true|false)\s*,\s*"(?<brief>[^"]*)"\s*,\s*"(?<full>[^"]*)"\s*,\s*(?<def>null|"(?<default>[^"]*)")\s*,\s*"(?<desc>(?:[^"\\]|\\.)*)"\s*\)'
    foreach ($m in [regex]::Matches($Source, $paramRx)) {
        $line = ($Source.Substring(0, $m.Index) -split "`n").Count
        $def = $null
        if ($m.Groups['default'].Success) { $def = $m.Groups['default'].Value }
        [void]$items.Add([pscustomobject]@{
            kind = 'parameter'; required = ($m.Groups['req'].Value -eq 'true')
            short = $m.Groups['brief'].Value; long = $m.Groups['full'].Value
            default = $def; description = $m.Groups['desc'].Value; line = $line
        })
    }
    return $items
}

function ConvertTo-OptionModels {
    param($Items)
    $models = New-Object System.Collections.ArrayList
    $seen = @{}
    foreach ($i in $Items) {
        $short = $i.short
        $long = $i.long
        if (-not $short -and $long) {
            $short = ($long -replace '^--', '')
        }
        if (-not $long -and $short) {
            if ($short -like '--*') { $long = $short; $short = $null }
            else { $long = '--' + ($short -replace '^-', '') }
        }
        if ($long -and -not $long.StartsWith('--')) { $long = '--' + $long }
        if ($short -and -not $short.StartsWith('-')) { $short = '-' + $short }
        $key = (@($short, $long) | Where-Object { $_ } | ForEach-Object { $_.ToLower() } | Sort-Object) -join '|'
        if ($seen.ContainsKey($key)) {
            $seen[$key].occurrences = [int]$seen[$key].occurrences + 1
            continue
        }
        $optName = 'unknown'
        if ($long) { $optName = $long } elseif ($short) { $optName = $short }
        $seen[$key] = [pscustomobject]@{
            name = $optName
            short = $short
            long = $long
            required = [bool]$i.required
            default = $i.default
            description = $i.description
            line = [int]$i.line
            kind = $i.kind
            occurrences = 1
        }
        [void]$models.Add($seen[$key])
    }
    return $models
}

function Get-EnvVars {
    param([string]$Source)
    $set = @{}
    foreach ($m in [regex]::Matches($Source, '\$\{?env:([A-Za-z_]\w*)')) {
        $name = $m.Groups[1].Value
        if (-not $set.ContainsKey($name)) { $set[$name] = 0 }
        $set[$name] = [int]$set[$name] + 1
    }
    $out = @()
    foreach ($k in $set.Keys) {
        $out += [pscustomobject]@{ name = $k; occurrences = [int]$set[$k] }
    }
    return $out
}

function Get-NativeMetadata {
    param($Tool)
    $result = [pscustomobject]@{
        commands = (New-Object System.Collections.ArrayList)
        ioctls = (New-Object System.Collections.ArrayList)
        exports = (New-Object System.Collections.ArrayList)
    }
    switch ($Tool.kind) {
        'dbgeng' {
            $files = Get-ChildItem -Path (Split-Path -Parent $Tool.artifact) -Recurse -Filter *.cpp -ErrorAction SilentlyContinue
            # The extension lives in PrivEditor/PrivEditor; locate it by name.
            $cpp = Get-ChildItem -Path $Root -Recurse -Filter PrivEditor.cpp -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($cpp) {
                $src = Get-Content -LiteralPath $cpp.FullName -Raw
                foreach ($m in [regex]::Matches($src, 'DECLARE_API\s*\(\s*(\w+)\s*\)')) {
                    $cmd = $m.Groups[1].Value
                    $usage = ''
                    $u = [regex]::Match($src, "(?s)Usage\s*:\s*!$cmd\s+([^\n]*)")
                    if ($u.Success) {
                        $usage = $u.Groups[1].Value
                        $usage = ($usage -replace '\\n.*$', '').Trim()
                        $usage = ($usage -replace '"\)\s*$', '').Trim()
                    }
                    [void]$result.commands.Add([pscustomobject]@{ name = "!$cmd"; usage = $usage; source = $cpp.FullName.Replace($Root, '') })
                }
            }
        }
        'driver' {
            $cpp = Get-ChildItem -Path $Root -Recurse -Filter PrivManDrv.cpp -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($cpp) {
                $src = Get-Content -LiteralPath $cpp.FullName -Raw
                foreach ($m in [regex]::Matches($src, '#define\s+(IOCTL_\w+)\s+CTL_CODE\(([^)]*)\)')) {
                    [void]$result.ioctls.Add([pscustomobject]@{
                        name = $m.Groups[1].Value
                        code = "CTL_CODE($($m.Groups[2].Value))"
                        source = $cpp.FullName.Replace($Root, '')
                    })
                }
            }
        }
        'dll' {
            $def = Get-ChildItem -Path $Root -Recurse -Filter "$($Tool.name).def" -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($def) {
                $src = Get-Content -LiteralPath $def.FullName -Raw
                foreach ($m in [regex]::Matches($src, '^\s*(\w+)\s*(?:%\d+\s*)?(?=\s*(?:\r?$|$))', 'Multiline')) {
                    [void]$result.exports.Add([pscustomobject]@{ name = $m.Groups[1].Value; source = $def.FullName.Replace($Root, '') })
                }
            }
        }
    }
    return $result
}

function Get-TargetArch {
    param($Tool, $Project)
    if (-not $Project) { return 'unknown' }
    $xml = Get-Content -LiteralPath $Project.FullName -Raw -ErrorAction SilentlyContinue
    if ($xml -match '<PlatformTarget>([^<]+)</PlatformTarget>') { return $Matches[1] }
    if ($xml -match '<Platform Condition[^>]*>([^<]+)</Platform>') {
        $p = $Matches[1]
        if ($p -eq 'x64') { return 'x64' }
        if ($p -eq 'Win32') { return 'x86' }
    }
    return 'AnyCPU'
}

function Get-Inventory {
    if (Test-Path -LiteralPath $InventoryPath) {
        return (Get-Content -LiteralPath $InventoryPath -Raw | ConvertFrom-Json)
    }
    Scan-Inventory | Out-Null
    return (Get-Content -LiteralPath $InventoryPath -Raw | ConvertFrom-Json)
}

function Scan-Inventory {
    $toolsJson = Get-ToolsJson
    $csprojMap = Get-CsprojMap
    $results = New-Object System.Collections.ArrayList

    $all = @()
    if ($toolsJson.tools) { $all += $toolsJson.tools }
    if ($toolsJson.native) { $all += $toolsJson.native }

    foreach ($t in $all) {
        $proj = $null
        $req = Get-PropValue $t 'requirements' 'none'
        $risk = Get-PropValue $t 'risk' 'high'
        $purpose = Get-PropValue $t 'purpose' ''
        $notes = Get-PropValue $t 'notes' ''
        $runnable = [bool](Get-PropValue $t 'runnable' $false)
        $helpRel = Get-PropValue $t 'help' ''
        $item = [pscustomobject]@{
            name = $t.name
            section = $t.section
            kind = $t.kind
            status = $t.status
            artifact = $t.artifact
            artifactExists = ($t.artifact -and (Test-Path -LiteralPath (Join-Path $Root $t.artifact)))
            runnable = $runnable
            compileOnly = ($t.status -match 'compile-only')
            native = ($t.kind -in @('dll', 'dbgeng', 'driver'))
            driver = ($t.kind -eq 'driver')
            platform = 'windows'
            arch = 'unknown'
            privilege = $req
            risk = $risk
            purpose = $purpose
            notes = $notes
            cliMode = 'none'
            options = @()
            envVars = @()
            nativeCommands = @()
            ioctls = @()
            exports = @()
            help = $null
            project = ''
            source = ''
        }

        if ($t.kind -eq 'exe') {
            $proj = Get-ProjectForTool -ToolName $t.name -CsprojMap $csprojMap
            if ($proj) {
                $item.project = $proj.FullName.Replace($Root, '')
                $csFiles = Get-ChildItem -LiteralPath $proj.DirectoryName -Recurse -Filter *.cs -ErrorAction SilentlyContinue
                $src = ($csFiles | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue }) -join "`n"
                $items = Parse-OptionsFromSource -Source $src
                $models = @(ConvertTo-OptionModels -Items $items)
                if ($models.Count -gt 0) {
                    $item.cliMode = 'options'
                    $item.options = @($models | ForEach-Object {
                        [pscustomobject]@{
                            name = $_.name
                            short = $_.short
                            long = $_.long
                            required = $_.required
                            default = $_.default
                            description = $_.description
                            kind = $_.kind
                            line = $_.line
                            occurrences = $_.occurrences
                        }
                    })
                }
                $envMap = @{}
                foreach ($f in $csFiles) {
                    $s = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
                    foreach ($m in [regex]::Matches($s, '\$\{?env:([A-Za-z_]\w*)')) {
                        $n = $m.Groups[1].Value
                        if (-not $envMap.ContainsKey($n)) { $envMap[$n] = 0 }
                        $envMap[$n] = [int]$envMap[$n] + 1
                    }
                }
                $item.envVars = @($envMap.Keys | ForEach-Object { [pscustomobject]@{ name = $_; occurrences = [int]$envMap[$_] } })
                $item.source = ($csFiles | Select-Object -First 1).FullName.Replace($Root, '')
            }
            $item.arch = Get-TargetArch -Tool $t -Project $proj
        }
        elseif ($t.kind -eq 'dbgeng' -or $t.kind -eq 'driver' -or $t.kind -eq 'dll') {
            $nm = Get-NativeMetadata -Tool $t
            $item.nativeCommands = @($nm.commands)
            $item.ioctls = @($nm.ioctls)
            $item.exports = @($nm.exports)
            $item.cliMode = 'native'
            if ($t.kind -eq 'driver') { $item.arch = 'x64/ARM64' }
            elseif ($t.kind -eq 'dbgeng') { $item.arch = 'x64' }
            else { $item.arch = 'native' }
        }

        $helpPath = Join-Path $Root ($helpRel -replace '^/', '')
        if ($helpRel -and (Test-Path -LiteralPath $helpPath)) {
            $item.help = [pscustomobject]@{ path = $helpRel; exists = $true; bytes = (Get-Item -LiteralPath $helpPath).Length }
        } else {
            $item.help = [pscustomobject]@{ path = $helpRel; exists = $false; bytes = 0 }
        }

        [void]$results.Add($item)
    }

    $inventory = [pscustomobject]@{
        generated = (Get-Date).ToString('o')
        root = $Root
        counts = [pscustomobject]@{
            total = $results.Count
            runnable = @($results | Where-Object { $_.runnable -and $_.artifactExists }).Count
            compileOnly = @($results | Where-Object { $_.compileOnly }).Count
            native = @($results | Where-Object { $_.native }).Count
            withOptions = @($results | Where-Object { $_.options.Count -gt 0 }).Count
            noCli = @($results | Where-Object { $_.cliMode -eq 'none' }).Count
        }
        tools = @($results)
    }

    $json = ConvertTo-Json -InputObject $inventory -Depth 12
    Set-Content -LiteralPath $InventoryPath -Value $json -Encoding UTF8

    $md = New-Object System.Collections.ArrayList
    [void]$md.Add("# PrivFu Windows target inventory")
    [void]$md.Add("")
    [void]$md.Add("Generated: $($inventory.generated)")
    [void]$md.Add("Root: $($inventory.root)")
    [void]$md.Add("")
    [void]$md.Add("Counts: total=$($inventory.counts.total), runnable=$($inventory.counts.runnable), compile-only=$($inventory.counts.compileOnly), native=$($inventory.counts.native), with-options=$($inventory.counts.withOptions), no-CLI=$($inventory.counts.noCli)")
    [void]$md.Add("")
    [void]$md.Add("| Tool | Section | Kind | Status | Arch | Priv | Risk | CLI opts | Required | Compile-only | Runnable | Artifact |")
    [void]$md.Add("|---|---|---|---|---|---|---|---|---|---|---|---|")
    foreach ($t in $results) {
        $req = ($t.options | Where-Object { $_.required } | ForEach-Object { $_.name }) -join ', '
        if (-not $req) { $req = '-' }
        [void]$md.Add("| $($t.name) | $($t.section) | $($t.kind) | $($t.status) | $($t.arch) | $($t.privilege) | $($t.risk) | $($t.options.Count) | $req | $($t.compileOnly) | $($t.runnable) | $($t.artifact) |")
    }
    [void]$md.Add("")
    [void]$md.Add("## Option detail")
    [void]$md.Add("")
    foreach ($t in $results) {
        if ($t.options.Count -eq 0) { continue }
        [void]$md.Add("### $($t.name)")
        [void]$md.Add("")
        [void]$md.Add("| Option | Required | Default | Description | Source |")
        [void]$md.Add("|---|---|---|---|---|")
        foreach ($o in $t.options) {
            $d = ($o.description -replace '\|', '\|')
            [void]$md.Add("| $($o.name) | $($o.required) | $(if ($null -ne $o.default) { $o.default } else { '' }) | $d | $($t.source):$($o.line) |")
        }
        [void]$md.Add("")
    }
    Set-Content -LiteralPath $InventoryMarkdown -Value ($md -join "`n") -Encoding UTF8

    Write-Host ("Scanned {0} targets -> {1}" -f $results.Count, $InventoryPath)
    Write-Host ("  runnable artifacts: {0}; compile-only: {1}; native: {2}; with options: {3}; no CLI: {4}" -f `
        $inventory.counts.runnable, $inventory.counts.compileOnly, $inventory.counts.native, $inventory.counts.withOptions, $inventory.counts.noCli)
    if ($Json) { ConvertTo-Json -InputObject $inventory -Depth 12 }
    return $inventory
}

function Show-TargetTable {
    param($Inventory, [string[]]$Tool, [string[]]$Section, [string[]]$Risk, [string]$RequirePrivilege, [string]$Filter, [switch]$IncludeCompileOnly, [switch]$IncludeNative, [switch]$JsonOut)
    $items = $Inventory.tools
    if (@($Tool).Count -gt 0) {
        $names = @()
        foreach ($x in $Tool) { $names += ($x -split ',') }
        $items = $items | Where-Object { $names -contains $_.name }
    }
    if (@($Section).Count -gt 0) {
        $secs = @()
        foreach ($x in $Section) { $secs += ($x -split ',') }
        $items = $items | Where-Object { $secs -contains $_.section }
    }
    if (@($Risk).Count -gt 0) {
        $risks = @()
        foreach ($x in $Risk) { $risks += ($x -split ',') }
        $items = $items | Where-Object { $risks -contains $_.risk }
    }
    if ($RequirePrivilege) { $items = $items | Where-Object { $_.privilege -eq $RequirePrivilege } }
    if ($Filter) { $items = $items | Where-Object { $_.name -match $Filter -or $_.section -match $Filter } }
    if (-not $IncludeCompileOnly) { $items = $items | Where-Object { -not $_.compileOnly } }
    if (-not $IncludeNative) { $items = $items | Where-Object { -not $_.native } }

    if ($JsonOut) {
        ConvertTo-Json -InputObject @($items) -Depth 12
        return
    }

    $rows = @($items | ForEach-Object {
        [pscustomobject]@{
            Name = $_.name
            Section = $_.section
            Kind = $_.kind
            Status = $_.status
            Arch = $_.arch
            Priv = $_.privilege
            Risk = $_.risk
            Opts = $_.options.Count
            Required = (@($_.options | Where-Object { $_.required } | ForEach-Object { $_.name }) -join ',')
            CompileOnly = $_.compileOnly
            Runnable = $_.runnable
            ArtifactExists = $_.artifactExists
        }
    })
    $rows | Format-Table -AutoSize | Out-String -Width 4096 | Write-Host
    Write-Host ("{0} target(s) matched." -f $rows.Count)
}

function Select-Targets {
    param(
        [string]$Name,
        [string[]]$Tool,
        [string[]]$Section,
        [string[]]$Risk,
        [string]$RequirePrivilege,
        [string]$Filter,
        [switch]$All,
        [switch]$IncludeCompileOnly,
        [switch]$IncludeNative,
        [string[]]$Arg,
        [hashtable]$Variables,
        [string]$OutPath
    )
    $inv = Get-Inventory
    $items = $inv.tools
    if (-not $All) {
        if (@($Tool).Count -eq 0 -and @($Section).Count -eq 0 -and @($Risk).Count -eq 0 -and -not $RequirePrivilege -and -not $Filter) {
            throw "Select criteria are required (use -Tool/-Section/-Risk/-Filter/-RequirePrivilege) or -All."
        }
        if (@($Tool).Count -gt 0) {
            $names = @()
            foreach ($x in $Tool) { $names += ($x -split ',') }
            $items = $items | Where-Object { $names -contains $_.name }
        }
        if (@($Section).Count -gt 0) {
            $secs = @()
            foreach ($x in $Section) { $secs += ($x -split ',') }
            $items = $items | Where-Object { $secs -contains $_.section }
        }
        if (@($Risk).Count -gt 0) {
            $risks = @()
            foreach ($x in $Risk) { $risks += ($x -split ',') }
            $items = $items | Where-Object { $risks -contains $_.risk }
        }
        if ($RequirePrivilege) { $items = $items | Where-Object { $_.privilege -eq $RequirePrivilege } }
        if ($Filter) { $items = $items | Where-Object { $_.name -match $Filter -or $_.section -match $Filter } }
    }
    if (-not $IncludeCompileOnly) { $items = $items | Where-Object { -not $_.compileOnly } }
    if (-not $IncludeNative) { $items = $items | Where-Object { -not $_.native } }

    $items = @($items)
    if ($items.Count -eq 0) { throw "No targets matched the selection criteria." }

    if (-not $Arg) { $Arg = @() }
    if (-not $Variables) { $Variables = @{} }

    $targets = foreach ($t in $items) {
        [pscustomobject]@{
            tool = $t.name
            args = @($Arg)
            includeCompileOnly = [bool]$IncludeCompileOnly
            includeNative = [bool]$IncludeNative
            timeoutSec = 30
            note = ''
        }
    }

    $selection = [pscustomobject]@{
        name = if ($Name) { $Name } else { 'selection-' + (Get-Date -Format 'yyyyMMdd-HHmmss') }
        created = (Get-Date).ToString('o')
        root = $Root
        variables = $Variables
        targets = @($targets)
    }
    $json = ConvertTo-Json -InputObject $selection -Depth 8
    if (-not $OutPath) { $OutPath = Join-Path $AutomationDir ("selection-{0}.json" -f ($selection.name -replace '[^\w\.-]','_')) }
    Set-Content -LiteralPath $OutPath -Value $json -Encoding UTF8
    Write-Host ("Wrote selection ({0} targets) -> {1}" -f $targets.Count, $OutPath)
    return $selection
}

function ConvertTo-PSString {
    param([Parameter(ValueFromPipeline = $true)][string]$Value)
    process {
        if ($null -eq $Value) { return "''" }
        return "'" + ($Value -replace "'", "''") + "'"
    }
}

function Expand-Arguments {
    param([string[]]$Arguments, [hashtable]$Variables)
    $out = New-Object System.Collections.ArrayList
    foreach ($a in $Arguments) {
        $v = $a
        foreach ($k in $Variables.Keys) {
            $v = $v -replace [regex]::Escape('${' + $k + '}'), [string]$Variables[$k]
        }
        [void]$out.Add($v)
    }
    return @($out)
}

function Get-Selection {
    param([string]$Path)
    if (-not $Path) { throw "Selection path is required." }
    if (-not (Test-Path -LiteralPath $Path)) { throw "Selection not found: $Path" }
    $sel = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    if (-not $sel.targets) { throw "Selection has no targets: $Path" }
    return $sel
}

function Resolve-TargetTool {
    param($Inventory, [string]$Name)
    return ($Inventory.tools | Where-Object { $_.name -eq $Name } | Select-Object -First 1)
}

function Test-RequiredOptions {
    param($Tool, [string[]]$Arguments)
    $missing = @()
    foreach ($o in $Tool.options) {
        if (-not $o.required) { continue }
        $found = $false
        foreach ($a in $Arguments) {
            if ($a -eq $o.short -or $a -eq $o.long) { $found = $true; break }
        }
        if (-not $found) { $missing += $o.name }
    }
    return $missing
}

function ConvertTo-ProcessArgument {
    param([string]$Value)
    if ($null -eq $Value) { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }
    $escaped = $Value -replace '"', '\"'
    $trailing = 0
    for ($i = $Value.Length - 1; $i -ge 0 -and $Value[$i] -eq '\'; $i--) { $trailing++ }
    if ($trailing -gt 0) { $escaped = $escaped + ('\' * $trailing) }
    return '"' + $escaped + '"'
}

function ConvertTo-ProcessArgumentList {
    param([string[]]$Values)
    return @($Values | ForEach-Object { ConvertTo-ProcessArgument -Value $_ })
}

function Invoke-Target {
    param(
        $Tool,
        [string[]]$Arguments,
        [bool]$IncludeCompileOnly,
        [bool]$IncludeNative,
        [bool]$Execute,
        [bool]$Yes,
        [bool]$LinuxMono,
        [bool]$AllowMissingRequired,
        [int]$TimeoutSec,
        [hashtable]$Variables
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $result = [pscustomobject]@{
        tool = $Tool.name
        status = 'ok'
        exitCode = $null
        durationMs = 0
        command = ''
        log = ''
        error = ''
        skipped = $false
    }

    if ($Tool.driver) {
        $result.status = 'skipped'
        $result.skipped = $true
        $result.error = 'Kernel driver is not executed by this tool; build/install/load it with MSVC/WDK and test separately.'
        return $result
    }
    if ($Tool.native -and -not $IncludeNative) {
        $result.status = 'skipped'
        $result.skipped = $true
        $result.error = 'Native/DLL/dbgeng target is not a standalone console app; include it only for documentation.'
        return $result
    }
    if ($Tool.compileOnly -and -not $IncludeCompileOnly) {
        $result.status = 'skipped'
        $result.skipped = $true
        $result.error = 'Compile-only COM-stub binary; include with -IncludeCompileOnly for smoke testing only.'
        return $result
    }
    $artifact = $Tool.artifact
    if ($artifact -and -not [System.IO.Path]::IsPathRooted($artifact)) { $artifact = Join-Path $Root $artifact }
    if (-not $artifact -or -not (Test-Path -LiteralPath $artifact)) {
        $result.status = if ($Execute) { 'failed' } else { 'blocked' }
        $result.error = "Artifact not found: $artifact"
        return $result
    }
    if (-not $AllowMissingRequired) {
        $helpRequested = ($Arguments -contains '-h' -or $Arguments -contains '--help')
        if (-not $helpRequested) {
            $missing = Test-RequiredOptions -Tool $Tool -Arguments $Arguments
            if ($missing.Count -gt 0) {
                $result.status = if ($Execute) { 'failed' } else { 'blocked' }
                $result.error = "Missing required option(s): $($missing -join ', ')"
                return $result
            }
        }
    }

    if (-not $Execute) {
        $result.status = 'dry-run'
        $result.command = (ConvertTo-ProcessArgumentList (@($Tool.artifact) + $Arguments)) -join ' '
        return $result
    }

    $isExe = ($Tool.kind -eq 'exe')
    if (-not $IsWindows -and -not $LinuxMono) {
        $result.status = 'failed'
        $result.error = 'Windows target; use -LinuxMono for a Mono smoke test or run on Windows.'
        return $result
    }
    if (-not $IsWindows -and $LinuxMono -and -not $isExe) {
        $result.status = 'skipped'
        $result.skipped = $true
        $result.error = 'Mono can only run .NET exes, not DLL/driver/native targets.'
        return $result
    }

    if (-not $Yes) {
        $ans = Read-Host ("Execute [{0}] {1}?" -f $Tool.name, ($Arguments -join ' '))
        if ($ans -notmatch '^(y|yes)$') {
            $result.status = 'skipped'
            $result.skipped = $true
            $result.error = 'Declined by user.'
            return $result
        }
    }

    $exe = $artifact
    $argList = @($Arguments)
    if (-not $IsWindows -and $LinuxMono -and $isExe) {
        $exe = 'mono'
        $argList = @($artifact) + $Arguments
    }

    $cmdText = (ConvertTo-ProcessArgumentList (@($exe) + $argList)) -join ' '
    $result.command = $cmdText

    $safe = ($Tool.name -replace '[^\w\.-]', '_')
    $logDir = Join-Path $LogsDir (Get-Date -Format 'yyyyMMdd-HHmmss')
    if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    $log = Join-Path $logDir "$safe.log"
    $result.log = $log

    $outFile = [System.IO.Path]::GetTempFileName()
    $errFile = [System.IO.Path]::GetTempFileName()
    try {
        $argString = (ConvertTo-ProcessArgumentList $argList) -join ' '
        $p = Start-Process -FilePath $exe -ArgumentList $argString -NoNewWindow -PassThru `
            -RedirectStandardOutput $outFile -RedirectStandardError $errFile
        if (-not $p.WaitForExit($TimeoutSec * 1000)) {
            try { $p.Kill() } catch { }
            $result.status = 'failed'
            $result.error = "Timeout after $TimeoutSec s."
        } else {
            $result.exitCode = $p.ExitCode
            if ($p.ExitCode -ne 0) {
                $result.status = 'failed'
                $result.error = "Exit code $($p.ExitCode)."
            } else {
                $result.status = 'ok'
            }
        }
        $stdout = ''
        $stderr = ''
        if (Test-Path -LiteralPath $outFile) { $stdout = Get-Content -LiteralPath $outFile -Raw -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $errFile) { $stderr = Get-Content -LiteralPath $errFile -Raw -ErrorAction SilentlyContinue }
        $combined = ""
        if ($stdout) { $combined += $stdout }
        if ($stderr) { $combined += "`n$stderr" }
        Set-Content -LiteralPath $log -Value $combined -Encoding UTF8
    } catch {
        $result.status = 'failed'
        $result.error = $_.Exception.Message
    } finally {
        Remove-Item -LiteralPath $outFile -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $errFile -ErrorAction SilentlyContinue
    }
    $sw.Stop()
    $result.durationMs = $sw.ElapsedMilliseconds
    return $result
}

function Run-Selection {
    param(
        $Selection,
        [bool]$Execute,
        [bool]$Yes,
        [bool]$ContinueOnError,
        [int]$TimeoutSec,
        [bool]$LinuxMono,
        [bool]$AllowMissingRequired,
        [bool]$IncludeCompileOnly,
        [bool]$IncludeNative,
        [hashtable]$Variables,
        [bool]$JsonOut,
        [string]$OutPath
    )
    $inv = Get-Inventory
    if (-not $Variables) { $Variables = @{} }
    $results = New-Object System.Collections.ArrayList
    $stop = $true

    foreach ($t in $Selection.targets) {
        $toolName = Get-PropValue $t 'tool' ''
        $tool = Resolve-TargetTool -Inventory $inv -Name $toolName
        if (-not $tool) {
            [void]$results.Add([pscustomobject]@{
                tool = $toolName; status = 'failed'; exitCode = $null; durationMs = 0
                command = ''; log = ''; error = "Unknown tool: $toolName"; skipped = $false
            })
            if (-not $ContinueOnError) { $stop = $false; break }
            continue
        }

        $args = @(Get-PropValue $t 'args' @())
        if ($t.PSObject.Properties.Name -contains 'variables' -and $t.variables) {
            foreach ($kv in $t.variables.PSObject.Properties) {
                $Variables[$kv.Name] = [string]$kv.Value
            }
        }
        $args = Expand-Arguments -Arguments $args -Variables $Variables
        $incCompile = [bool](Get-PropValue $t 'includeCompileOnly' $false) -or $IncludeCompileOnly
        $incNative = [bool](Get-PropValue $t 'includeNative' $false) -or $IncludeNative

        $r = Invoke-Target -Tool $tool -Arguments $args -IncludeCompileOnly $incCompile -IncludeNative $incNative `
            -Execute $Execute -Yes $Yes -LinuxMono $LinuxMono -AllowMissingRequired $AllowMissingRequired `
            -TimeoutSec $TimeoutSec -Variables $Variables
        [void]$results.Add($r)

        if ($Execute) {
            switch ($r.status) {
                'ok' { Write-Host ("[ok] {0} ({1} ms)" -f $r.tool, $r.durationMs) }
                'dry-run' { Write-Host ("[dry-run] {0}: {1}" -f $r.tool, $r.command) }
                default {
                    Write-Host ("[{0}] {1}: {2}" -f $r.status.ToUpper(), $r.tool, $r.error)
                    if (-not $ContinueOnError) { $stop = $false; break }
                }
            }
        } else {
            switch ($r.status) {
                'dry-run' { Write-Host ("[dry-run] {0}: {1}" -f $r.tool, $r.command) }
                'blocked' { Write-Host ("[BLOCKED] {0}: {1}" -f $r.tool, $r.error) }
                'skipped' { Write-Host ("[SKIPPED] {0}: {1}" -f $r.tool, $r.error) }
                default { Write-Host ("[{0}] {1}: {2}" -f $r.status.ToUpper(), $r.tool, $r.error) }
            }
        }

        if (-not $ContinueOnError -and -not $stop -and $r.status -in @('failed', 'skipped')) { break }
    }

    $summary = [pscustomobject]@{
        root = $Root
        execute = [bool]$Execute
        total = $results.Count
        ok = @($results | Where-Object { $_.status -eq 'ok' }).Count
        dryRun = @($results | Where-Object { $_.status -eq 'dry-run' }).Count
        blocked = @($results | Where-Object { $_.status -eq 'blocked' }).Count
        failed = @($results | Where-Object { $_.status -eq 'failed' }).Count
        skipped = @($results | Where-Object { $_.status -eq 'skipped' }).Count
        results = @($results)
    }
    $json = ConvertTo-Json -InputObject $summary -Depth 10
    if ($OutPath) { Set-Content -LiteralPath $OutPath -Value $json -Encoding UTF8; Write-Host "Results -> $OutPath" }
    if ($JsonOut) { Write-Output $json }
    else {
        Write-Host ("`n{0} target(s): {1} ok, {2} dry-run, {3} blocked, {4} failed, {5} skipped" -f `
            $summary.total, $summary.ok, $summary.dryRun, $summary.blocked, $summary.failed, $summary.skipped)
    }
    if ($summary.failed -gt 0 -or $summary.blocked -gt 0) { return 1 }
    return 0
}

function New-PlanScript {
    param($Selection, $Inventory, [hashtable]$Variables, [bool]$IncludeCompileOnly, [bool]$IncludeNative)
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('# PrivFu generated runbook')
    [void]$lines.Add("# Generated: $(Get-Date -Format 'o')")
    [void]$lines.Add("# Root: $($Inventory.root)")
    [void]$lines.Add('# REVIEW BEFORE EXECUTION. These commands can change system state.')
    [void]$lines.Add('# Dry-run by default: every target is printed and skipped. Re-run with -Execute -Yes to execute.')
    [void]$lines.Add('[CmdletBinding()]')
    [void]$lines.Add('param(')
    [void]$lines.Add('    [switch]$Execute,')
    [void]$lines.Add('    [switch]$Yes')
    [void]$lines.Add(')')
    [void]$lines.Add('')
    [void]$lines.Add('$doExecute = [bool]($Execute -and $Yes)')
    [void]$lines.Add('if (-not $doExecute) {')
    [void]$lines.Add("    Write-Host 'DRY RUN: no commands will execute. Re-run with -Execute -Yes to execute.' -ForegroundColor Yellow")
    [void]$lines.Add('}')
    [void]$lines.Add('')
    [void]$lines.Add('$ErrorActionPreference = ''Continue''')
    [void]$lines.Add(('$Root = ' + (ConvertTo-PSString $Inventory.root)))
    [void]$lines.Add('')
    [void]$lines.Add('$Variables = @{')
    foreach ($k in $Variables.Keys) {
        [void]$lines.Add(('  {0} = {1}' -f (ConvertTo-PSString $k), (ConvertTo-PSString ([string]$Variables[$k]))))
    }
    [void]$lines.Add('}')
    [void]$lines.Add('')
    [void]$lines.Add('function Expand-Arg([string]$s) {')
    [void]$lines.Add('    $out = $s')
    $expandLine = @'
    foreach ($k in $Variables.Keys) { $out = $out -replace [regex]::Escape('${' + $k + '}'), [string]$Variables[$k] }
'@
    [void]$lines.Add($expandLine.Trim())
    [void]$lines.Add('    return $out')
    [void]$lines.Add('}')
    [void]$lines.Add('')
    [void]$lines.Add('$targets = @(')
    foreach ($t in $Selection.targets) {
        $toolName = Get-PropValue $t 'tool' ''
        $tool = Resolve-TargetTool -Inventory $Inventory -Name $toolName
        if (-not $tool) {
            [void]$lines.Add("    @{ Name='$toolName'; Missing='$toolName' }")
            continue
        }
        $exe = $tool.artifact
        if (-not [System.IO.Path]::IsPathRooted($exe)) { $exe = Join-Path $Inventory.root $exe }
        $argsPs = (@(Get-PropValue $t 'args' @()) | ForEach-Object { ConvertTo-PSString (Expand-Arg -String $_ -Variables $Variables) }) -join ', '
        $compile = ($tool.compileOnly -and -not ([bool](Get-PropValue $t 'includeCompileOnly' $false) -or $IncludeCompileOnly))
        $native = ($tool.native -and -not ([bool](Get-PropValue $t 'includeNative' $false) -or $IncludeNative))
        $driver = [bool]$tool.driver
        $note = ''
        if ($compile) { $note = 'compile-only COM stub; skip' }
        elseif ($driver) { $note = 'kernel driver; do not execute from this runbook' }
        elseif ($native) { $note = 'native/dbgeng target; load under WinDbg/OS separately' }
        $cb = if ($compile) { '$true' } else { '$false' }
        $nb = if ($native) { '$true' } else { '$false' }
        $db = if ($driver) { '$true' } else { '$false' }
        [void]$lines.Add("    @{ Name=$($tool.name | ConvertTo-PSString); Exe=$($exe | ConvertTo-PSString); Args=@($argsPs); CompileOnly=$cb; Native=$nb; Driver=$db; Note=$($note | ConvertTo-PSString) }")
    }
    [void]$lines.Add(')')
    [void]$lines.Add('')
    [void]$lines.Add('$script:rbFailed = $false')
    [void]$lines.Add('foreach ($t in $targets) {')
    [void]$lines.Add('    Write-Host "`n=== $($t.Name) ===" -ForegroundColor Cyan')
    [void]$lines.Add('    if ($t.Missing) { Write-Warning "Unknown tool: $($t.Missing)"; continue }')
    [void]$lines.Add('    if ($t.Driver) { Write-Warning $t.Note; continue }')
    [void]$lines.Add('    if ($t.Native) { Write-Warning $t.Note; continue }')
    [void]$lines.Add('    if (-not (Test-Path -LiteralPath $t.Exe)) { Write-Warning "Missing artifact: $($t.Exe)"; continue }')
    [void]$lines.Add('    if ($t.CompileOnly) { Write-Warning $t.Note; continue }')
    [void]$lines.Add('    $argList = @()')
    [void]$lines.Add('    foreach ($a in $t.Args) { $argList += (Expand-Arg $a) }')
    [void]$lines.Add('    if (-not $doExecute) {')
    [void]$lines.Add("        Write-Host ('DRY RUN: ' + (`$t.Exe) + ' ' + (`$argList -join ' ')) -ForegroundColor DarkGray")
    [void]$lines.Add('        continue')
    [void]$lines.Add('    }')
    [void]$lines.Add('    $log = Join-Path (Join-Path $Root ''automation/logs'') ((Get-Date -Format ''yyyyMMdd-HHmmss'') + ''_'' + ($t.Name -replace ''[^\w\.-]'', ''_'') + ''.log'')')
    [void]$lines.Add('    New-Item -ItemType Directory -Path (Split-Path -Parent $log) -Force | Out-Null')
    [void]$lines.Add('    Write-Host ("+ " + (($t.Exe) + '' '' + ($argList -join '' '')))')
    [void]$lines.Add('    try {')
    [void]$lines.Add('        & $t.Exe @argList 2>&1 | Tee-Object -FilePath $log')
    [void]$lines.Add('        $code = $LASTEXITCODE')
    [void]$lines.Add('        Write-Host ("exit={0}" -f $code)')
    [void]$lines.Add('        if ($code -ne 0) { $script:rbFailed = $true }')
    [void]$lines.Add('    }')
    [void]$lines.Add('    catch {')
    [void]$lines.Add('        $script:rbFailed = $true')
    [void]$lines.Add('        Write-Host ("[!] failed: $($_.Exception.Message)") -ForegroundColor Red')
    [void]$lines.Add('    }')
    [void]$lines.Add('}')
    [void]$lines.Add('if ($script:rbFailed) { exit 1 }')
    return ($lines -join "`n")
}

function Expand-Arg {
    param([string]$String, [hashtable]$Variables)
    $out = $String
    foreach ($k in $Variables.Keys) {
        $out = $out -replace [regex]::Escape('${' + $k + '}'), [string]$Variables[$k]
    }
    return $out
}

function Plan-Selection {
    param($SelectionPath, [string]$OutPath, [string]$Format, [bool]$IncludeCompileOnly, [bool]$IncludeNative, [hashtable]$Variables)
    $sel = Get-Selection -Path $SelectionPath
    $inv = Get-Inventory
    if (-not $Variables) { $Variables = @{} }
    if ($sel.variables) {
        foreach ($kv in $sel.variables.PSObject.Properties) { $Variables[$kv.Name] = [string]$kv.Value }
    }

    if ($Format -eq 'json') {
        $plan = [pscustomobject]@{
            root = $Root
            selection = $sel.name
            generated = (Get-Date).ToString('o')
            targets = @($sel.targets | ForEach-Object {
                $tool = Resolve-TargetTool -Inventory $inv -Name $_.tool
                $args = Expand-Arguments -Arguments @($_.args) -Variables $Variables
                [pscustomobject]@{
                    tool = $_.tool
                    artifact = if ($tool) { $tool.artifact } else { '' }
                    exists = ($tool -and $tool.artifactExists)
                    compileOnly = ($tool -and $tool.compileOnly -and -not ($_.includeCompileOnly -or $IncludeCompileOnly))
                    native = ($tool -and $tool.native -and -not ($_.includeNative -or $IncludeNative))
                    driver = ($tool -and $tool.driver)
                    required = @($tool.options | Where-Object { $_.required } | ForEach-Object { $_.name })
                    args = $args
                    command = if ($tool) { (@($tool.artifact) + $args) -join ' ' } else { '' }
                }
            })
        }
        $json = ConvertTo-Json -InputObject $plan -Depth 10
        if (-not $OutPath) { $OutPath = Join-Path $AutomationDir 'plan.json' }
        Set-Content -LiteralPath $OutPath -Value $json -Encoding UTF8
        Write-Host "Plan JSON -> $OutPath"
        return $plan
    }

    $ps = New-PlanScript -Selection $sel -Inventory $inv -Variables $Variables -IncludeCompileOnly $IncludeCompileOnly -IncludeNative $IncludeNative
    if (-not $OutPath) { $OutPath = Join-Path $AutomationDir 'runbook.ps1' }
    Set-Content -LiteralPath $OutPath -Value $ps -Encoding UTF8
    Write-Host "Runbook -> $OutPath"
    return $OutPath
}

function Run-CustomWorkflow {
    param($WorkflowPath, [bool]$Execute, [bool]$Yes, [bool]$ContinueOnError, [int]$TimeoutSec, [bool]$LinuxMono, [bool]$AllowMissingRequired, [bool]$IncludeCompileOnly, [bool]$IncludeNative, [hashtable]$Variables, [bool]$JsonOut, [string]$OutPath)
    $wf = Get-Content -LiteralPath $WorkflowPath -Raw | ConvertFrom-Json
    if (-not $wf.steps) { throw "Workflow has no steps: $WorkflowPath" }
    if (-not $Variables) { $Variables = @{} }
    $wfVars = Get-PropValue $wf 'variables' $null
    if ($wfVars) {
        foreach ($kv in $wfVars.PSObject.Properties) { $Variables[$kv.Name] = [string]$kv.Value }
    }
    $targets = foreach ($s in $wf.steps) {
        $stepArgs = Get-PropValue $s 'args' @()
        $incCompile = [bool](Get-PropValue $s 'includeCompileOnly' $false)
        $incNative = [bool](Get-PropValue $s 'includeNative' $false)
        $stepTimeout = Get-PropValue $s 'timeoutSec' $TimeoutSec
        [pscustomobject]@{
            tool = $s.tool
            args = @($stepArgs)
            includeCompileOnly = [bool]($incCompile -or $IncludeCompileOnly)
            includeNative = [bool]($incNative -or $IncludeNative)
            timeoutSec = if ($stepTimeout) { [int]$stepTimeout } else { $TimeoutSec }
            note = ''
        }
    }
    $wfName = Get-PropValue $wf 'name' 'workflow'
    $sel = [pscustomobject]@{
        name = $wfName
        created = (Get-Date).ToString('o')
        root = $Root
        variables = $Variables
        targets = @($targets)
    }
    $code = Run-Selection -Selection $sel -Execute $Execute -Yes $Yes -ContinueOnError $ContinueOnError `
        -TimeoutSec $TimeoutSec -LinuxMono $LinuxMono -AllowMissingRequired $AllowMissingRequired `
        -IncludeCompileOnly $IncludeCompileOnly -IncludeNative $IncludeNative -Variables $Variables `
        -JsonOut $JsonOut -OutPath $OutPath
    return $code
}

function Show-BuiltinWorkflow {
    param($Name, $SelectionPath, [bool]$Execute, [bool]$Yes, [bool]$ContinueOnError, [int]$TimeoutSec, [bool]$LinuxMono, [bool]$AllowMissingRequired, [bool]$IncludeCompileOnly, [bool]$IncludeNative, [hashtable]$Variables, [bool]$JsonOut, [string]$OutPath, [string]$Format)
    switch ($Name.ToLower()) {
        'discovery' {
            $inv = Scan-Inventory
            if ($JsonOut) { ConvertTo-Json -InputObject $inv -Depth 12 }
            return 0
        }
        'help' {
            if (-not $SelectionPath) { throw "help workflow requires -Selection." }
            $sel = Get-Selection -Path $SelectionPath
            foreach ($t in $sel.targets) {
                $tArgs = @(Get-PropValue $t 'args' @())
                if ($tArgs -notcontains '-h' -and $tArgs -notcontains '--help') { $tArgs = @($tArgs) + @('-h') }
                if ($t.PSObject.Properties.Name -contains 'args') { $t.args = $tArgs }
                else { $t | Add-Member -NotePropertyName args -NotePropertyValue $tArgs }
            }
            $sel.variables = $Variables
            return (Run-Selection -Selection $sel -Execute $Execute -Yes $Yes -ContinueOnError $ContinueOnError `
                -TimeoutSec $TimeoutSec -LinuxMono $LinuxMono -AllowMissingRequired $AllowMissingRequired `
                -IncludeCompileOnly $IncludeCompileOnly -IncludeNative $IncludeNative -Variables $Variables `
                -JsonOut $JsonOut -OutPath $OutPath)
        }
        'plan' {
            if (-not $SelectionPath) { throw "plan workflow requires -Selection." }
            Plan-Selection -SelectionPath $SelectionPath -OutPath $OutPath -Format $Format `
                -IncludeCompileOnly $IncludeCompileOnly -IncludeNative $IncludeNative -Variables $Variables | Out-Null
            return 0
        }
        'priv2admin' {
            if ($Execute) {
                return (Invoke-Priv2Admin -Action 'run' -RootOverride '' -Privilege '' -Impact '' -ToolType '' `
                    -Execute $Execute -Yes $Yes -ContinueOnError $ContinueOnError -TimeoutSec $TimeoutSec `
                    -LinuxMono $LinuxMono -AllowMissingRequired $AllowMissingRequired `
                    -IncludeCompileOnly $IncludeCompileOnly -IncludeNative $IncludeNative -Variables $Variables `
                    -JsonOut $JsonOut -OutPath $OutPath -Format $Format)
            }
            return (Invoke-Priv2Admin -Action 'plan' -RootOverride '' -Privilege '' -Impact '' -ToolType '' `
                -Execute $Execute -Yes $Yes -ContinueOnError $ContinueOnError -TimeoutSec $TimeoutSec `
                -LinuxMono $LinuxMono -AllowMissingRequired $AllowMissingRequired `
                -IncludeCompileOnly $IncludeCompileOnly -IncludeNative $IncludeNative -Variables $Variables `
                -JsonOut $JsonOut -OutPath $OutPath -Format $Format)
        }
        default { throw "Unknown built-in workflow: $Name (use discovery|help|plan|priv2admin or a workflow JSON path)" }
    }
}

function Show-Help {
    Get-Help -Name $MyInvocation.MyCommand.Name -Full | Out-String -Width 200 | Write-Host
}

function Get-Priv2AdminRoot {
    param([string]$Preferred)
    if ($Preferred -and (Test-Path -LiteralPath $Preferred)) {
        return (Resolve-Path -LiteralPath $Preferred).Path
    }
    $candidates = @(
        (Join-Path (Split-Path -Parent $Root) 'Priv2Admin'),
        (Join-Path $Root 'Priv2Admin'),
        (Join-Path $Root '..' 'Priv2Admin')
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath (Join-Path $c 'README.md')) { return (Resolve-Path -LiteralPath $c).Path }
    }
    throw "Priv2Admin repository not found. Clone https://github.com/techted89/Priv2Admin.git and pass -Priv2AdminRoot."
}

function Read-MdTable {
    param([string]$Path, [int]$Columns)
    $rows = New-Object System.Collections.ArrayList
    foreach ($line in Get-Content -LiteralPath $Path) {
        $s = $line.Trim()
        if (-not $s.StartsWith('|')) { continue }
        $s = $s.Substring(1)
        if ($s.EndsWith('|')) { $s = $s.Substring(0, $s.Length - 1) }
        $parts = [regex]::Split($s, '(?<!\\)\|')
        for ($i = 0; $i -lt $parts.Count; $i++) {
            $parts[$i] = ($parts[$i].Trim() -replace '\\\|', '|')
        }
        if ($parts.Count -ne $Columns) { continue }
        $first = $parts[0].Trim()
        if ($first -match '^:?-{3,}:?$') { continue }
        if ($first.ToLower() -eq 'privilege' -or $first.ToLower() -eq 'systeminformationclass') { continue }
        [void]$rows.Add($parts)
    }
    return $rows
}

function Get-ThirdPartyNames {
    param([string]$Text)
    $known = [ordered]@{
        'potato.exe' = 'potato.exe'
        'rottenpotato.exe' = 'RottenPotato'
        'RottenPotatoNG' = 'RottenPotatoNG'
        'Juicy Potato' = 'Juicy Potato'
        'SweetPotato' = 'SweetPotato'
        'RemotePotato0' = 'RemotePotato0'
        'RogueWinRM' = 'RogueWinRM'
        'Impacket' = 'Impacket'
        'secretsdump.py' = 'secretsdump.py'
        'psexec.py' = 'psexec.py'
        'SeBackupPrivilege' = 'SeBackupPrivilege (giuliano108)'
        'szkg64.sys' = 'szkg64.sys'
        'Copy-FileSeBackupPrivilege' = 'Copy-FileSeBackupPrivilege'
    }
    $out = New-Object System.Collections.ArrayList
    foreach ($k in $known.Keys) {
        if ($Text -match [regex]::Escape($k)) {
            $name = $known[$k]
            if (-not ($out | Where-Object { $_ -eq $name })) { [void]$out.Add($name) }
        }
    }
    return @($out)
}

function Get-BuiltinCommands {
    param([string]$Text)
    $out = New-Object System.Collections.ArrayList
    foreach ($m in [regex]::Matches($Text, '`([^`]+)`')) {
        $c = $m.Groups[1].Value.Trim()
        if ($c -match '^(cmd(?:\.exe)?\s|shutdown(?:\.exe)?\s|takeown(?:\.exe)?\s|icacls(?:\.exe)?\s|wevtutil(?:\.exe)?\s|tzutil(?:\.exe)?\s|reg\s|secretsdump\.py\s|psexec\.py\s|start\s+/realtime)') {
            if (-not ($out | Where-Object { $_ -eq $c })) { [void]$out.Add($c) }
        }
    }
    return @($out)
}

function Import-Priv2Admin {
    param([string]$RootOverride)
    $repo = Get-Priv2AdminRoot -Preferred $RootOverride
    $readme = Join-Path $repo 'README.md'
    if (-not (Test-Path -LiteralPath $readme)) { throw "Missing Priv2Admin README: $readme" }

    $commit = ''
    if (Test-Path -LiteralPath (Join-Path $repo '.git')) {
        try { $commit = (& git -C $repo rev-parse HEAD 2>$null | Select-Object -First 1) } catch { $commit = '' }
    }

    $playbooks = New-Object System.Collections.ArrayList
    $seen = @{}
    foreach ($r in (Read-MdTable -Path $readme -Columns 5)) {
        $priv = (($r[0] -replace '<br>\s*', '/' -replace '`', '' -replace '\s+', ' ').Trim())
        $impact = ($r[1] -replace '\*\*?', '').Trim()
        if ($impact -eq '_Unknown_') { $impact = 'Unknown' }
        $toolCell = (($r[2] -split '<br>')[0]).Trim()
        if ($toolCell -match '3rd party') { $toolType = '3rd party tool' }
        elseif ($toolCell -match 'PowerShell') { $toolType = 'PowerShell' }
        elseif ($toolCell -match 'Built-in') { $toolType = 'Built-in commands' }
        elseif ($toolCell -in '-', '?') { $toolType = 'None' }
        else { $toolType = $toolCell }

        $exec = ($r[3] -replace '<br>\s*', ' ').Trim()
        $remarks = $r[4]
        $text = "$exec $remarks"

        $tool = $null
        if ($text -match 'PrivFu/tree/main/(?:[^)"]*/)?([A-Za-z0-9_]+PoC)') { $tool = $matches[1] }
        $artifact = ''
        $exists = $false
        if ($tool) {
            $artifact = Join-Path $Root "artifacts/Release/$tool.exe"
            $exists = Test-Path -LiteralPath $artifact
        }

        $entry = [pscustomobject]@{
            privilege = $priv
            impact = $impact
            toolType = $toolType
            executionPath = $exec
            remarks = $remarks
            privfucTool = $tool
            artifact = $artifact
            artifactExists = $exists
            mapped = [bool]$tool
            thirdPartyTools = @(Get-ThirdPartyNames -Text $text)
            builtinCommands = @(Get-BuiltinCommands -Text $text)
            source = 'README.md'
            supplementary = $false
        }
        if (-not $seen.ContainsKey($priv.ToLower())) {
            $seen[$priv.ToLower()] = $true
            [void]$playbooks.Add($entry)
        }
    }

    # SeBackupPrivilege.md contains the full SeBackup path; use it to enrich
    # the README summary row rather than adding a duplicate/parsed fragment.
    $seBackup = Join-Path $repo 'SeBackupPrivilege.md'
    if (Test-Path -LiteralPath $seBackup) {
        $line = Get-Content -LiteralPath $seBackup | Where-Object { $_ -match '^\|\`SeBackup\`\|' } | Select-Object -First 1
        if ($line) {
            $s = $line.Trim()
            $s = $s.Substring(1)
            if ($s.EndsWith('|')) { $s = $s.Substring(0, $s.Length - 1) }
            $parts = [regex]::Split($s, '(?<!\\)\|')
            for ($i = 0; $i -lt $parts.Count; $i++) {
                $parts[$i] = ($parts[$i].Trim() -replace '\\\|', '|')
            }
            if ($parts.Count -eq 5) {
                $priv = (($parts[0] -replace '<br>\s*', '/' -replace '`', '' -replace '\s+', ' ').Trim())
                $exec = ($parts[3] -replace '<br>\s*', ' ').Trim()
                $remarks = $parts[4]
                $text = "$exec $remarks"
                $tool = $null
                if ($text -match 'PrivFu/tree/main/(?:[^)"]*/)?([A-Za-z0-9_]+PoC)') { $tool = $matches[1] }
                $artifact = ''
                $exists = $false
                if ($tool) {
                    $artifact = Join-Path $Root "artifacts/Release/$tool.exe"
                    $exists = Test-Path -LiteralPath $artifact
                }
                $full = [pscustomobject]@{
                    privilege = $priv
                    impact = ($parts[1] -replace '\*\*?', '').Trim()
                    toolType = '3rd party tool'
                    executionPath = $exec
                    remarks = $remarks
                    privfucTool = $tool
                    artifact = $artifact
                    artifactExists = $exists
                    mapped = [bool]$tool
                    thirdPartyTools = @(Get-ThirdPartyNames -Text $text)
                    builtinCommands = @(Get-BuiltinCommands -Text $text)
                    source = 'SeBackupPrivilege.md'
                    supplementary = $true
                }
                $old = $playbooks | Where-Object { $_.privilege -eq $priv } | Select-Object -First 1
                if (-not $full.privfucTool -and $old -and $old.privfucTool) {
                    $full.privfucTool = $old.privfucTool
                    $full.artifact = $old.artifact
                    $full.artifactExists = $old.artifactExists
                    $full.mapped = $true
                }
                $replaced = $false
                for ($i = 0; $i -lt $playbooks.Count; $i++) {
                    if ($playbooks[$i].privilege -eq $priv) {
                        $playbooks[$i] = $full
                        $replaced = $true
                        break
                    }
                }
                if (-not $replaced) { [void]$playbooks.Add($full) }
            }
        }
    }

    $ntInfo = New-Object System.Collections.ArrayList
    foreach ($file in @('NtQuerySystemInformation.md', 'NtSetSystemInformation.md')) {
        $p = Join-Path $repo $file
        if (-not (Test-Path -LiteralPath $p)) { continue }
        foreach ($r in (Read-MdTable -Path $p -Columns 3)) {
            [void]$ntInfo.Add([pscustomobject]@{
                source = $file
                systemInformationClass = $r[0]
                privilege = $r[1]
                remarks = $r[2]
            })
        }
    }

    $thirdParty = New-Object System.Collections.ArrayList
    $tpSeen = @{}
    foreach ($p in $playbooks) {
        foreach ($t in $p.thirdPartyTools) {
            $key = $t.ToLower()
            if (-not $tpSeen.ContainsKey($key)) {
                $tpSeen[$key] = $true
                [void]$thirdParty.Add([pscustomobject]@{ name = $t; usedBy = @($p.privilege) })
            }
            else {
                $existing = $thirdParty | Where-Object { $_.name.ToLower() -eq $key } | Select-Object -First 1
                if ($existing -and ($existing.usedBy -notcontains $p.privilege)) {
                    $existing.usedBy = @($existing.usedBy) + @($p.privilege)
                }
            }
        }
    }

    $inventory = [pscustomobject]@{
        source = 'Priv2Admin'
        repo = 'https://github.com/techted89/Priv2Admin.git'
        commit = $commit
        imported = (Get-Date).ToString('o')
        root = $repo
        playbookCount = $playbooks.Count
        mappedCount = @($playbooks | Where-Object { $_.mapped }).Count
        playbooks = @($playbooks)
        thirdPartyTools = @($thirdParty)
        ntInfo = @($ntInfo)
    }

    $json = ConvertTo-Json -InputObject $inventory -Depth 12
    Set-Content -LiteralPath (Join-Path $AutomationDir 'priv2admin-playbooks.json') -Value $json -Encoding UTF8

    $md = New-Object System.Collections.ArrayList
    [void]$md.Add('# Priv2Admin privilege playbooks')
    [void]$md.Add("")
    [void]$md.Add("Source: $($inventory.repo)")
    [void]$md.Add("Commit: $($inventory.commit)")
    [void]$md.Add("Imported: $($inventory.imported)")
    [void]$md.Add("")
    [void]$md.Add("Playbooks: $($inventory.playbookCount); mapped to PrivFu PoCs: $($inventory.mappedCount)")
    [void]$md.Add("")
    [void]$md.Add("| Privilege | Impact | Tool type | PrivFu PoC | Mapped | Third-party tools |")
    [void]$md.Add("|---|---|---|---|---|---|")
    foreach ($p in $playbooks) {
        $tp = ($p.thirdPartyTools -join ', ')
        if (-not $tp) { $tp = '-' }
        [void]$md.Add("| $($p.privilege) | $($p.impact) | $($p.toolType) | $(if ($p.privfucTool) { $p.privfucTool } else { '-' }) | $($p.mapped) | $tp |")
    }
    [void]$md.Add("")
    [void]$md.Add('## NtQuery/NtSetSystemInformation privilege requirements')
    [void]$md.Add("")
    [void]$md.Add("| Source | SystemInformationClass | Privilege | Remarks |")
    [void]$md.Add("|---|---|---|---|")
    foreach ($n in $ntInfo) {
        [void]$md.Add("| $($n.source) | $($n.systemInformationClass) | $($n.privilege) | $($n.remarks) |")
    }
    Set-Content -LiteralPath (Join-Path $AutomationDir 'priv2admin-playbooks.md') -Value ($md -join "`n") -Encoding UTF8

    Write-Host ("Imported {0} playbooks ({1} mapped) -> automation/priv2admin-playbooks.json" -f $inventory.playbookCount, $inventory.mappedCount)
    return $inventory
}

function Get-Priv2AdminPlaybooks {
    param([string]$RootOverride)
    $p = Join-Path $AutomationDir 'priv2admin-playbooks.json'
    if (Test-Path -LiteralPath $p) {
        return (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json)
    }
    return (Import-Priv2Admin -RootOverride $RootOverride)
}

function Test-ToolHasHelp {
    param($Tool)
    if (-not $Tool) { return $false }
    return @($Tool.options | Where-Object { $_.short -eq '-h' -or $_.long -eq '--help' }).Count -gt 0
}

function Write-Priv2AdminNoHelp {
    param($NoHelp)
    $nh = Join-Path $AutomationDir 'priv2admin-nohelp.md'
    $nhd = New-Object System.Collections.ArrayList
    [void]$nhd.Add('# Priv2Admin mapped rows without CLI help')
    [void]$nhd.Add("")
    [void]$nhd.Add('These PoCs are mapped by Priv2Admin but their source has no -h/--help option, so the automation will not run them blindly.')
    [void]$nhd.Add('')
    [void]$nhd.Add('| Privilege | PrivFu PoC | Artifact exists | Note |')
    [void]$nhd.Add('|---|---|---|---|')
    foreach ($p in $NoHelp) {
        [void]$nhd.Add("| $($p.privilege) | $(if ($p.privfucTool) { $p.privfucTool } else { '-' }) | $($p.artifactExists) | Manual review required |")
    }
    Set-Content -LiteralPath $nh -Value ($nhd -join "`n") -Encoding UTF8
    return $nh
}

function Invoke-Priv2Admin {
    param(
        [string]$Action = 'list',
        [string]$RootOverride = '',
        [string]$Privilege = '',
        [string]$Impact = '',
        [string]$ToolType = '',
        [switch]$MappedOnly,
        [bool]$Execute,
        [bool]$Yes,
        [bool]$ContinueOnError,
        [int]$TimeoutSec,
        [bool]$LinuxMono,
        [bool]$AllowMissingRequired,
        [bool]$IncludeCompileOnly,
        [bool]$IncludeNative,
        [hashtable]$Variables,
        [bool]$JsonOut,
        [string]$OutPath,
        [string]$Format = 'ps1'
    )
    $inv = Get-Priv2AdminPlaybooks -RootOverride $RootOverride
    $items = @($inv.playbooks)
    if ($Privilege) { $items = $items | Where-Object { $_.privilege -like $Privilege } }
    if ($Impact) { $items = $items | Where-Object { $_.impact -like $Impact } }
    if ($ToolType) { $items = $items | Where-Object { $_.toolType -like $ToolType } }
    if ($MappedOnly) { $items = $items | Where-Object { $_.mapped } }
    $items = @($items)

    $toolLookup = @{}
    foreach ($t in (Get-Inventory).tools) { $toolLookup[$t.name] = $t }
    $mapped = New-Object System.Collections.ArrayList
    $noHelp = New-Object System.Collections.ArrayList
    foreach ($p in @($items | Where-Object { $_.mapped })) {
        $tool = $toolLookup[$p.privfucTool]
        if ($tool -and (Test-ToolHasHelp $tool)) {
            [void]$mapped.Add([pscustomobject]@{ playbook = $p; tool = $tool })
        } else {
            [void]$noHelp.Add($p)
        }
    }
    $mapped = @($mapped)

    switch ($Action.ToLower()) {
        'import' {
            $inv2 = Import-Priv2Admin -RootOverride $RootOverride
            if ($JsonOut) { $obj = $inv2; Write-Output (ConvertTo-Json -InputObject $obj -Depth 12) }
            return 0
        }
        'list' {
            if ($JsonOut) {
                $obj = [pscustomobject]@{ root = $inv.root; commit = $inv.commit; count = $items.Count; playbooks = $items }
                Write-Output (ConvertTo-Json -InputObject $obj -Depth 12)
                return 0
            } else {
                $rows = @($items | ForEach-Object {
                    [pscustomobject]@{
                        Privilege = $_.privilege
                        Impact = $_.impact
                        ToolType = $_.toolType
                        PrivFuPoC = $(if ($_.privfucTool) { $_.privfucTool } else { '-' })
                        Mapped = $_.mapped
                        HasHelp = $(if ($_.privfucTool -and $toolLookup.ContainsKey($_.privfucTool)) { (Test-ToolHasHelp $toolLookup[$_.privfucTool]) } else { $false })
                        ThirdParty = $(if ($_.thirdPartyTools.Count) { $_.thirdPartyTools.Count } else { 0 })
                    }
                })
                $rows | Format-Table -AutoSize | Out-String -Width 4096 | Write-Host
                Write-Host ("{0} playbook(s) matched." -f $rows.Count)
            }
            return 0
        }
        'plan' {
            if ($mapped.Count -eq 0) {
                if (-not $OutPath) { $OutPath = Join-Path $AutomationDir 'priv2admin-runbook.ps1' }
                $rb = @(
                    '# Priv2Admin mapped runbook',
                    "# Generated: $(Get-Date -Format 'o')",
                    '# No mapped PrivFu PoC exposes -h/--help; automation will not execute them blindly.',
                    '# Review automation/priv2admin-nohelp.md and run manually with explicit arguments.'
                ) -join "`n"
                Set-Content -LiteralPath $OutPath -Value $rb -Encoding UTF8
                $nh = Write-Priv2AdminNoHelp $noHelp
                Write-Host "No help-capable mapped targets; manual runbook -> $OutPath"
                Write-Host "No-help manual review -> $nh"
                return 0
            }
            $targets = foreach ($m in $mapped) {
                [pscustomobject]@{
                    tool = $m.tool.name
                    args = @('-h')
                    includeCompileOnly = $false
                    includeNative = $false
                    timeoutSec = 30
                    note = $m.playbook.privilege
                }
            }
            $selPath = Join-Path $AutomationDir 'priv2admin-selection.json'
            $sel = [pscustomobject]@{
                name = 'Priv2Admin mapped discovery'
                created = (Get-Date).ToString('o')
                root = $Root
                variables = @{}
                targets = @($targets)
            }
            Set-Content -LiteralPath $selPath -Value (ConvertTo-Json -InputObject $sel -Depth 8) -Encoding UTF8
            if (-not $OutPath) { $OutPath = Join-Path $AutomationDir 'priv2admin-runbook.ps1' }
            Plan-Selection -SelectionPath $selPath -OutPath $OutPath -Format $Format `
                -IncludeCompileOnly $IncludeCompileOnly -IncludeNative $IncludeNative -Variables $Variables | Out-Null

            $unmapped = @($items | Where-Object { -not $_.mapped })
            $um = Join-Path $AutomationDir 'priv2admin-unmapped.md'
            $umd = New-Object System.Collections.ArrayList
            [void]$umd.Add('# Priv2Admin rows without a direct PrivFu PoC')
            [void]$umd.Add("")
            [void]$umd.Add("These rows are guidance/tooling paths; they are not executed by the generated runbook.")
            [void]$umd.Add("")
            [void]$umd.Add("| Privilege | Impact | Tool type | Execution path | Third-party tools |")
            [void]$umd.Add("|---|---|---|---|---|")
            foreach ($p in $unmapped) {
                $tp = ($p.thirdPartyTools -join ', ')
                if (-not $tp) { $tp = '-' }
                [void]$umd.Add("| $($p.privilege) | $($p.impact) | $($p.toolType) | $($p.executionPath) | $tp |")
            }
            Set-Content -LiteralPath $um -Value ($umd -join "`n") -Encoding UTF8

            $nh = Write-Priv2AdminNoHelp $noHelp

            Write-Host ("Runbook -> {0}" -f $OutPath)
            Write-Host ("Unmapped guidance -> {0}" -f $um)
            Write-Host ("No-help manual review -> {0}" -f $nh)
            return 0
        }
        'run' {
            if ($mapped.Count -eq 0) {
                $nh = Write-Priv2AdminNoHelp $noHelp
                Write-Host "Refusing to run: no help-capable mapped targets. Manual review -> $nh"
                return 2
            }
            $targets = foreach ($m in $mapped) {
                [pscustomobject]@{
                    tool = $m.tool.name
                    args = @('-h')
                    includeCompileOnly = $false
                    includeNative = $false
                    timeoutSec = 30
                    note = $m.playbook.privilege
                }
            }
            $selPath = Join-Path $AutomationDir 'priv2admin-selection.json'
            $sel = [pscustomobject]@{
                name = 'Priv2Admin mapped discovery'
                created = (Get-Date).ToString('o')
                root = $Root
                variables = @{}
                targets = @($targets)
            }
            Set-Content -LiteralPath $selPath -Value (ConvertTo-Json -InputObject $sel -Depth 8) -Encoding UTF8
            $selObj = Get-Selection -Path $selPath
            return (Run-Selection -Selection $selObj -Execute $Execute -Yes $Yes -ContinueOnError $ContinueOnError `
                -TimeoutSec $TimeoutSec -LinuxMono $LinuxMono -AllowMissingRequired $AllowMissingRequired `
                -IncludeCompileOnly $IncludeCompileOnly -IncludeNative $IncludeNative -Variables $Variables `
                -JsonOut $JsonOut -OutPath $OutPath)
        }
        default { throw "Unknown priv2admin action: $Action (use list|import|plan|run)" }
    }
}

# ---------------------------------------------------------------------------
# Command dispatch
# ---------------------------------------------------------------------------
$variables = @{}
foreach ($v in $Variable) {
    $parts = $v -split '=', 2
    if ($parts.Count -ne 2) { throw "Invalid -Variable '$v' (expected name=value)." }
    $variables[$parts[0]] = $parts[1]
}

$exit = 0
switch ($Command) {
    'scan' {
        $inv = Scan-Inventory
        if ($Out) {
            Set-Content -LiteralPath $Out -Value (ConvertTo-Json -InputObject $inv -Depth 12) -Encoding UTF8
            Write-Host "Inventory JSON -> $Out"
        }
        $exit = 0
    }
    'targets' {
        if (-not (Test-Path -LiteralPath $InventoryPath)) { Scan-Inventory | Out-Null }
        $inv = Get-Inventory
        $items = $inv.tools
        if (@($Tool).Count -gt 0) {
            $names = @(); foreach ($x in $Tool) { $names += ($x -split ',') }
            $items = $items | Where-Object { $names -contains $_.name }
        }
        if (@($Section).Count -gt 0) {
            $secs = @(); foreach ($x in $Section) { $secs += ($x -split ',') }
            $items = $items | Where-Object { $secs -contains $_.section }
        }
        if (@($Risk).Count -gt 0) {
            $risks = @(); foreach ($x in $Risk) { $risks += ($x -split ',') }
            $items = $items | Where-Object { $risks -contains $_.risk }
        }
        if ($RequirePrivilege) { $items = $items | Where-Object { $_.privilege -eq $RequirePrivilege } }
        if ($Filter) { $items = $items | Where-Object { $_.name -match $Filter -or $_.section -match $Filter } }
        if (-not $IncludeCompileOnly) { $items = $items | Where-Object { -not $_.compileOnly } }
        if (-not $IncludeNative) { $items = $items | Where-Object { -not $_.native } }
        if ($Json) { ConvertTo-Json -InputObject @($items) -Depth 12 }
        else {
            $rows = @($items | ForEach-Object {
                [pscustomobject]@{
                    Name = $_.name; Section = $_.section; Kind = $_.kind; Status = $_.status
                    Arch = $_.arch; Priv = $_.privilege; Risk = $_.risk; Opts = $_.options.Count
                    Required = (@($_.options | Where-Object { $_.required } | ForEach-Object { $_.name }) -join ',')
                    CompileOnly = $_.compileOnly; Runnable = $_.runnable; Artifact = $_.artifact
                }
            })
            $rows | Format-Table -AutoSize | Out-String -Width 4096 | Write-Host
            Write-Host ("{0} target(s) matched." -f $rows.Count)
        }
        $exit = 0
    }
    'select' {
        $sel = Select-Targets -Tool $Tool -Section $Section -Risk $Risk `
            -RequirePrivilege $RequirePrivilege -Filter $Filter -All:$All `
            -IncludeCompileOnly:$IncludeCompileOnly -IncludeNative:$IncludeNative `
            -Arg $Arg -Variables $variables -OutPath $Out
        if ($Json) { ConvertTo-Json -InputObject $sel -Depth 8 }
        $exit = 0
    }
    'plan' {
        if (-not $Selection) { throw "plan requires -Selection." }
        $out = Plan-Selection -SelectionPath $Selection -OutPath $Out -Format $Format `
            -IncludeCompileOnly:$IncludeCompileOnly -IncludeNative:$IncludeNative -Variables $variables
        $exit = 0
    }
    'run' {
        if (-not $Selection) { throw "run requires -Selection." }
        $sel = Get-Selection -Path $Selection
        $code = Run-Selection -Selection $sel -Execute:$Execute -Yes:$Yes -ContinueOnError:$ContinueOnError `
            -TimeoutSec $TimeoutSec -LinuxMono:$LinuxMono -AllowMissingRequired:$AllowMissingRequired `
            -IncludeCompileOnly:$IncludeCompileOnly -IncludeNative:$IncludeNative -Variables $variables `
            -JsonOut:$Json -OutPath $Out
        $exit = $code
    }
    'workflow' {
        if (-not $Workflow) { throw "workflow requires -Workflow (discovery|help|plan|priv2admin or a JSON path)." }
        if (Test-Path -LiteralPath $Workflow -PathType Leaf) {
            $code = Run-CustomWorkflow -WorkflowPath $Workflow -Execute:$Execute -Yes:$Yes `
                -ContinueOnError:$ContinueOnError -TimeoutSec $TimeoutSec -LinuxMono:$LinuxMono `
                -AllowMissingRequired:$AllowMissingRequired -IncludeCompileOnly:$IncludeCompileOnly `
                -IncludeNative:$IncludeNative -Variables $variables -JsonOut:$Json -OutPath $Out
            $exit = $code
        } else {
            $code = Show-BuiltinWorkflow -Name $Workflow -SelectionPath $Selection -Execute:$Execute -Yes:$Yes `
                -ContinueOnError:$ContinueOnError -TimeoutSec $TimeoutSec -LinuxMono:$LinuxMono `
                -AllowMissingRequired:$AllowMissingRequired -IncludeCompileOnly:$IncludeCompileOnly `
                -IncludeNative:$IncludeNative -Variables $variables -JsonOut:$Json -OutPath $Out -Format $Format
            $exit = $code
        }
    }
    'priv2admin' {
        $code = Invoke-Priv2Admin -Action $Action -RootOverride $Priv2AdminRoot -Privilege $Privilege `
            -Impact $Impact -ToolType $ToolType -MappedOnly:$MappedOnly -Execute:$Execute -Yes:$Yes `
            -ContinueOnError:$ContinueOnError -TimeoutSec $TimeoutSec -LinuxMono:$LinuxMono `
            -AllowMissingRequired:$AllowMissingRequired -IncludeCompileOnly:$IncludeCompileOnly `
            -IncludeNative:$IncludeNative -Variables $variables -JsonOut:$Json -OutPath $Out -Format $Format
        $exit = $code
    }
    'help' {
        Show-Help
        $exit = 0
    }
}

exit $exit