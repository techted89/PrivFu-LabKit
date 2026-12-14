<#
.SYNOPSIS
    Validates and executes the PrivFu/Cookbook component registry.

.DESCRIPTION
    Single orchestrator for the unified LabKit workflow. It:
      * loads automation/component-registry.json;
      * enforces unique component IDs and unique (Subsystem, Intent, Route) signatures;
      * verifies artifacts/build projects and Cookbook coverage;
      * builds one shared host context and evaluates preconditions once;
      * filters by safeReadOnly / preconditions / selection;
      * dry-runs by default; live execution requires -Execute and, for non-safe
        components, -IncludeLabSetup.

.PARAMETER LabRoot
    PrivFu-LabKit root. Defaults to two levels above this script.

.PARAMETER ManifestPath
    Component registry JSON. Defaults to <LabRoot>/automation/component-registry.json.

.PARAMETER ComponentIds
    Specific component IDs to include. Defaults to all safe-read-only components.

.PARAMETER AuditRegistryOnly
    Validate the registry and exit; no host context/execution.

.PARAMETER List
    List registry components and readiness without executing.

.PARAMETER Execute
    Live execution. Non-safe components additionally require -IncludeLabSetup.

.PARAMETER IncludeLabSetup
    Include components with safeReadOnly=false (lab setup/mutation).

.PARAMETER Json
    Emit machine-readable JSON instead of tables.

.PARAMETER Out
    Optional JSON results path.

.EXAMPLE
    .\Invoke-LabOrchestrator.ps1 -AuditRegistryOnly

.EXAMPLE
    .\Invoke-LabOrchestrator.ps1 -List

.EXAMPLE
    .\Invoke-LabOrchestrator.ps1 -ComponentIds svc-unquoted-provision -Execute -IncludeLabSetup
#>
[CmdletBinding()]
param(
    [string]$LabRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$ManifestPath = (Join-Path $PSScriptRoot '..\..\automation\component-registry.json'),
    [string[]]$ComponentIds,
    [switch]$AuditRegistryOnly,
    [switch]$List,
    [switch]$Execute,
    [switch]$IncludeLabSetup,
    [switch]$Json,
    [string]$Out,
    [int]$TimeoutSec = 30
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
trap { Write-Host "TRAP: $($_.Exception.Message)" -ForegroundColor Red; Write-Host $_.ScriptStackTrace -ForegroundColor DarkGray; exit 1 }

. (Join-Path $PSScriptRoot '..\tools\core\LabKit.Common.ps1')

$LabRoot = (Resolve-Path -LiteralPath $LabRoot).Path
$ComponentIds = @($ComponentIds | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if (-not (Test-Path -LiteralPath $ManifestPath)) { throw "Component manifest not found: $ManifestPath" }
$manifest = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
$CookbookRoot = Join-Path $LabRoot 'cookbook'
$LogsDir = Join-Path $LabRoot 'automation/logs'
if (-not (Test-Path -LiteralPath $LogsDir)) { New-Item -ItemType Directory -Path $LogsDir -Force | Out-Null }

function Test-Precondition {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][psobject]$Context
    )

    switch ($Name) {
        'IsElevated' { return [bool]$Context.IsElevated }
        'IsAdminGroup' { return [bool]$Context.IsAdminGroup }
        'DotNet48Present' { return (Test-DotNetRuntime -MinRelease 528040 -Context $Context) }
        'HasPowerShell' { return [bool](Test-ToolAvailable -Name 'powershell') }
        'HasWinRM' { return [bool](Test-ToolAvailable -Name 'winrm') }
        'IsInteractive' { return ($Host.Name -eq 'ConsoleHost') }
        'Session0' { return ([int](Get-Process -Id $PID).SessionId) -eq 0 }
        default {
            if ($Name -like 'HasSe*') {
                $priv = $Name -replace '^Has', 'Se'
                if ($priv -notmatch 'Privilege$') { $priv += 'Privilege' }
                return (Test-TokenPrivilege -Name $priv -Context $Context)
            }
            throw "Unknown precondition identifier: $Name"
        }
    }
}

function Get-CoveredPaths {
    param($Manifest, [string]$Root)
    $covered = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    function Add-Path([string]$p) {
        if (-not $p) { return }
        try { [void]$covered.Add((Resolve-Path -LiteralPath $p -ErrorAction Stop).Path) } catch { }
    }
    foreach ($c in $Manifest.components) {
        Add-Path (Join-Path $Root $c.artifactPath)
        if ($c.buildProject) { Add-Path (Join-Path $Root $c.buildProject) }
        if ($c.entryPoint -and (Test-Path -LiteralPath (Join-Path $Root $c.entryPoint) -PathType Leaf)) { Add-Path (Join-Path $Root $c.entryPoint) }
        if ($c.artifactPath -and (Test-Path -LiteralPath (Join-Path $Root $c.artifactPath) -PathType Container)) {
            Get-ChildItem -LiteralPath (Join-Path $Root $c.artifactPath) -Recurse -File -ErrorAction SilentlyContinue |
                ForEach-Object { [void]$covered.Add($_.FullName) }
        }
    }
    foreach ($a in $Manifest.assets) {
        Add-Path (Join-Path $Root $a.path)
        if ($a.path -and (Test-Path -LiteralPath (Join-Path $Root $a.path) -PathType Container)) {
            Get-ChildItem -LiteralPath (Join-Path $Root $a.path) -Recurse -File -ErrorAction SilentlyContinue |
                ForEach-Object { [void]$covered.Add($_.FullName) }
        }
    }
    return $covered
}

function Test-ComponentRegistry {
    param($Manifest, [string]$Root, [string]$CookbookRoot, [psobject]$Context)

    $errors = New-Object System.Collections.Generic.List[object]
    $warnings = New-Object System.Collections.Generic.List[object]
    $seenIds = @{}
    $seenSignatures = @{}
    $rows = New-Object System.Collections.Generic.List[object]

    $allowedHandlers = @('PowerShellScript','PowerShellFunction','NativeBinary','BuildProject','ReferenceOnly','Library','DbgEngExtension')
    $allowedStates = @('Runnable','BuildRequired','ReferenceOnly')

    foreach ($c in $Manifest.components) {
        $issues = New-Object System.Collections.Generic.List[string]
        if ($seenIds.ContainsKey($c.id)) { $errors.Add([pscustomobject]@{ Id=$c.id; Issue="Duplicate component ID" }); continue }
        $seenIds[$c.id] = $true

        $signature = '{0}::{1}::{2}' -f $c.subsystem, $c.intent, $c.route
        if ($seenSignatures.ContainsKey($signature)) {
            $errors.Add([pscustomobject]@{ Id=$c.id; Issue="Duplicate functional route '$signature' (also $($seenSignatures[$signature]))" })
            continue
        }
        $seenSignatures[$signature] = $c.id

        if ($allowedHandlers -notcontains $c.handlerType) { $issues.Add("Unknown handlerType '$($c.handlerType)'") }
        if ($allowedStates -notcontains $c.state) { $issues.Add("Unknown state '$($c.state)'") }
        if ($c.preconditions -notcontains $null) {
            foreach ($p in $c.preconditions) {
                try { [void](Test-Precondition -Name $p -Context $Context) }
                catch { $issues.Add("Unknown precondition '$p'") }
            }
        }
        if ($c.mutuallyExclusiveWith -contains $c.id) { $issues.Add("Component cannot be mutually exclusive with itself") }
        foreach ($other in $c.mutuallyExclusiveWith) {
            if ($other -eq $c.id) { continue }
            if (-not ($Manifest.components | Where-Object { $_.id -eq $other })) { $issues.Add("mutuallyExclusiveWith references unknown ID '$other'") }
        }

        $artifact = Join-Path $Root $c.artifactPath
        $exists = Test-Path -LiteralPath $artifact
        $size = if ($exists -and (Test-Path -LiteralPath $artifact -PathType Leaf)) { (Get-Item -LiteralPath $artifact).Length } else { 0 }
        switch ($c.state) {
            'Runnable' {
                if (-not $exists -or $size -le 0) { $issues.Add("Runnable artifact missing or zero-byte: $($c.artifactPath)") }
            }
            'ReferenceOnly' {
                if (-not $exists) { $issues.Add("ReferenceOnly artifact missing: $($c.artifactPath)") }
            }
            'BuildRequired' {
                if (-not $c.allowMissing -and (-not $exists -or $size -le 0)) {
                    if (-not $c.buildProject -or -not (Test-Path -LiteralPath (Join-Path $Root $c.buildProject))) {
                        $issues.Add("BuildRequired artifact/build project missing: $($c.artifactPath)")
                    }
                }
            }
        }
        if ($c.handlerType -eq 'BuildProject') {
            if (-not $c.buildProject -or -not (Test-Path -LiteralPath (Join-Path $Root $c.buildProject))) {
                $issues.Add("BuildProject component missing buildProject: $($c.buildProject)")
            }
        }

        foreach ($e in $issues) { $errors.Add([pscustomobject]@{ Id=$c.id; Issue=$e }) }

        $ready = ($issues.Count -eq 0 -and $exists -and ($size -gt 0 -or $c.state -eq 'ReferenceOnly' -or $c.state -eq 'BuildRequired'))
        $rows.Add([pscustomobject]@{
            Id = $c.id
            Source = $c.source
            Subsystem = $c.subsystem
            Intent = $c.intent
            Route = $c.route
            State = $c.state
            Handler = $c.handlerType
            SafeReadOnly = [bool]$c.safeReadOnly
            ArtifactPath = $c.artifactPath
            Ready = $ready
            Issue = if ($issues.Count) { $issues -join '; ' } else { '' }
        })
    }

    # Coverage: every real cookbook file must be referenced by a component or asset.
    $covered = Get-CoveredPaths -Manifest $Manifest -Root $Root
    $cookbookFiles = Get-ChildItem -LiteralPath $CookbookRoot -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object {
            $_.FullName -notmatch '[\\/](obj|bin|out)[\\/]' -and
            $_.FullName -notmatch '[\\/]\.git[\\/]'
        }
    foreach ($f in $cookbookFiles) {
        if (-not $covered.Contains($f.FullName)) {
            $relative = $f.FullName.Substring($CookbookRoot.Length) -replace '^[\\/]+', ''
            $warnings.Add([pscustomobject]@{ Id='coverage'; Issue="Uncovered Cookbook file: $relative" })
        }
    }

    # Coverage: every tools.json artifact must map to a registry component.
    $toolsPath = Join-Path $Root 'automation/tools.json'
    if (Test-Path -LiteralPath $toolsPath) {
        $tools = Get-Content -LiteralPath $toolsPath -Raw | ConvertFrom-Json
        $componentArtifacts = @($Manifest.components | ForEach-Object { $_.artifactPath })
        foreach ($t in @($tools.tools) + @($tools.native)) {
            if (-not $t.artifact) { continue }
            $mapped = ''
            if ($t.artifact -like 'artifacts/Release/*') {
                if ($t.kind -eq 'dll' -or $t.kind -eq 'dbgeng') {
                    $libName = if ($t.name -match '\.(dll|sys)$') { $t.name } else { "$($t.name).dll" }
                    $mapped = "bin/windows-x64/Libraries/$libName"
                }
                else { $mapped = "bin/windows-x64/PoCs/$($t.section)/$($t.name).exe" }
            }
            elseif ($t.artifact -like 'artifacts/CompileOnly/*') {
                $mapped = "bin/windows-x64/CompileOnly/$($t.name).exe"
            }
            elseif ($t.name -eq 'PrivManDrv') {
                $mapped = 'bin/windows-x64/PrivManDrv.sys'
            }
            if ($mapped -and $componentArtifacts -notcontains $mapped -and -not ($t.name -eq 'PrivManDrv')) {
                $warnings.Add([pscustomobject]@{ Id='privfu-coverage'; Issue="Uncovered PrivFu artifact mapping: $($t.artifact) -> $mapped" })
            }
        }
    }

    return [PSCustomObject]@{
        Ok = ($errors.Count -eq 0)
        Errors = $errors
        Warnings = $warnings
        Components = $rows
    }
}

function Invoke-LabComponent {
    param(
        [Parameter(Mandatory)][psobject]$Component,
        [Parameter(Mandatory)][psobject]$Context,
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][bool]$LiveExecution
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $base = [PSCustomObject]@{
        Id = $Component.id
        Source = $Component.source
        Subsystem = $Component.subsystem
        Intent = $Component.intent
        Route = $Component.route
        State = $Component.state
        Handler = $Component.handlerType
        SafeReadOnly = [bool]$Component.safeReadOnly
        Preconditions = @($Component.preconditions)
        Status = ''
        Reason = ''
        ExitCode = $null
        DurationMs = 0
    }

    foreach ($pre in $Component.preconditions) {
        if (-not (Test-Precondition -Name $pre -Context $Context)) {
            $sw.Stop()
            $base.Status = 'Skipped'
            $base.Reason = "Precondition not met: $pre"
            $base.DurationMs = $sw.ElapsedMilliseconds
            return $base
        }
    }

    $target = Join-Path $Root $Component.artifactPath
    if (-not (Test-Path -LiteralPath $target)) {
        $sw.Stop()
        $base.Status = 'MissingArtifact'
        $base.Reason = "Artifact not found: $target"
        $base.DurationMs = $sw.ElapsedMilliseconds
        return $base
    }

    if ($Component.state -eq 'BuildRequired' -and -not $Component.allowRun) {
        $sw.Stop()
        $base.Status = 'BuildRequired'
        $base.Reason = 'Build required before execution (compile-only/stub or driver dependency)'
        $base.DurationMs = $sw.ElapsedMilliseconds
        return $base
    }

    if ($Component.requiresArgs -and (-not $Component.args -or @($Component.args).Count -eq 0)) {
        $sw.Stop()
        $base.Status = 'NeedsArgs'
        $base.Reason = 'Component requires command-line arguments; manifest args are empty'
        $base.DurationMs = $sw.ElapsedMilliseconds
        return $base
    }

    if (-not $LiveExecution) {
        $sw.Stop()
        $base.Status = 'DryRunReady'
        $base.Reason = "Route '$($Component.route)' / $($Component.handlerType) ready; live execution requires -Execute"
        $base.DurationMs = $sw.ElapsedMilliseconds
        return $base
    }

    try {
        switch ($Component.handlerType) {
            'ReferenceOnly' {
                $sw.Stop()
                $base.Status = 'ReferenceOnly'
                $base.Reason = 'Reference asset; no execution'
                $base.DurationMs = $sw.ElapsedMilliseconds
                return $base
            }
            'Library' {
                $sw.Stop()
                $base.Status = 'NotExecutable'
                $base.Reason = 'Library/DLL; load through the intended host/debugger'
                $base.DurationMs = $sw.ElapsedMilliseconds
                return $base
            }
            'DbgEngExtension' {
                $sw.Stop()
                $base.Status = 'NotExecutable'
                $base.Reason = 'WinDbg extension; load with .load under WinDbg'
                $base.DurationMs = $sw.ElapsedMilliseconds
                return $base
            }
            'BuildProject' {
                $proj = if ($Component.buildProject) { Join-Path $Root $Component.buildProject } else { $target }
                $out = & dotnet build $proj -c Release --nologo 2>&1
                $code = $LASTEXITCODE
                $sw.Stop()
                $base.Status = if ($code -eq 0) { 'Built' } else { 'BuildFailed' }
                $base.Reason = "dotnet build $proj"
                $base.ExitCode = $code
                $base.DurationMs = $sw.ElapsedMilliseconds
                $base | Add-Member -NotePropertyName Output -NotePropertyValue ($out -join "`n") -Force
                return $base
            }
            'PowerShellScript' {
                $args = @()
                if ($Component.args) { $args = @($Component.args) }
                $output = & $target @args 2>&1
                $code = $LASTEXITCODE
                $sw.Stop()
                $base.Status = 'Executed'
                $base.Reason = "Script via route '$($Component.route)'"
                $base.ExitCode = $code
                $base.DurationMs = $sw.ElapsedMilliseconds
                $base | Add-Member -NotePropertyName Output -NotePropertyValue ($output -join "`n") -Force
                return $base
            }
            'PowerShellFunction' {
                . $target
                $args = @()
                if ($Component.args) { $args = @($Component.args) }
                $output = & $Component.entryPoint -HostContext $Context @args 2>&1
                $code = $LASTEXITCODE
                $sw.Stop()
                $base.Status = 'Executed'
                $base.Reason = "Function '$($Component.entryPoint)' via route '$($Component.route)'"
                $base.ExitCode = $code
                $base.DurationMs = $sw.ElapsedMilliseconds
                $base | Add-Member -NotePropertyName Output -NotePropertyValue ($output -join "`n") -Force
                return $base
            }
            'NativeBinary' {
                $args = @()
                if ($Component.args) { $args = @($Component.args) }
                $output = & $target @args 2>&1
                $code = $LASTEXITCODE
                $sw.Stop()
                $base.Status = 'Executed'
                $base.Reason = "Native binary via route '$($Component.route)'"
                $base.ExitCode = $code
                $base.DurationMs = $sw.ElapsedMilliseconds
                $base | Add-Member -NotePropertyName Output -NotePropertyValue ($output -join "`n") -Force
                return $base
            }
            default {
                $sw.Stop()
                $base.Status = 'UnsupportedHandler'
                $base.Reason = "Unsupported handlerType '$($Component.handlerType)'"
                $base.DurationMs = $sw.ElapsedMilliseconds
                return $base
            }
        }
    }
    catch {
        $sw.Stop()
        $base.Status = 'Failed'
        $base.Reason = $_.Exception.Message
        $base.DurationMs = $sw.ElapsedMilliseconds
        return $base
    }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
$sharedContext = Get-SharedHostContext
try {
    $registry = Test-ComponentRegistry -Manifest $manifest -Root $LabRoot -CookbookRoot $CookbookRoot -Context $sharedContext
}
catch {
    Write-Host "Registry validation crashed: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor DarkGray
    exit 1
}

if ($Json) {
    if ($Out) { $registry | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Out -Encoding UTF8 }
    else { $registry | ConvertTo-Json -Depth 20 }
    if ($AuditRegistryOnly -or $List) { exit 0 }
}
elseif ($AuditRegistryOnly -or $List) {
    $registry.Components | Format-Table Id,Source,Subsystem,State,Handler,SafeReadOnly,Ready -AutoSize
    Write-Host ''
    $compCount = $registry.Components.Count
    $errCount = $registry.Errors.Count
    $warnCount = $registry.Warnings.Count
    Write-Host ("Registry: {0} component(s), {1} error(s), {2} warning(s)" -f $compCount, $errCount, $warnCount) -ForegroundColor $(if ($registry.Ok) { 'Green' } else { 'Red' })
    foreach ($e in $registry.Errors) { Write-Host " [ERROR] $($e.Id): $($e.Issue)" -ForegroundColor Red }
    foreach ($w in $registry.Warnings) { Write-Host " [WARN] $($w.Id): $($w.Issue)" -ForegroundColor Yellow }
    if (-not $registry.Ok) { exit 1 }
    exit 0
}

if (-not $registry.Ok) {
    Write-Host 'Registry validation failed; aborting before execution.' -ForegroundColor Red
    $registry.Errors | ForEach-Object { Write-Host " [ERROR] $($_.Id): $($_.Issue)" -ForegroundColor Red }
    exit 1
}

$context = $sharedContext
$selected = @($manifest.components)
if ($ComponentIds -and $ComponentIds.Count -gt 0) {
    $selected = @($selected | Where-Object { $ComponentIds -contains $_.id })
    if ($selected.Count -ne $ComponentIds.Count) {
        $selectedIds = @($selected | ForEach-Object { $_.id })
        $missing = @($ComponentIds | Where-Object { $_ -notin $selectedIds })
        if ($missing.Count) { Write-Host "Unknown component ID(s): $($missing -join ', ')" -ForegroundColor Red; exit 2 }
    }
}
if (-not $IncludeLabSetup) {
    $selected = @($selected | Where-Object { $_.safeReadOnly -eq $true })
}
if ($Execute -and -not $IncludeLabSetup) {
    $unsafe = @($selected | Where-Object { $_.safeReadOnly -ne $true })
    if ($unsafe.Count -gt 0) {
        $selected = @($selected | Where-Object { $_.safeReadOnly -eq $true })
        Write-Host 'Non-safe components skipped because -IncludeLabSetup was not supplied.' -ForegroundColor Yellow
    }
}

if ($List) {
    $selected | Format-Table Id,Source,Subsystem,Intent,Route,State,Handler,SafeReadOnly -AutoSize -Wrap
    exit 0
}

# Apply alternative-route priority: keep the highest-priority route per group.
$kept = New-Object System.Collections.Generic.List[object]
$skipped = New-Object System.Collections.Generic.List[object]
foreach ($group in ($selected | Where-Object { $_.alternativeGroup } | Group-Object alternativeGroup)) {
    $ordered = @($group.Group | Sort-Object @{Expression={ if ($_.priority) { $_.priority } else { 0 } }; Descending=$true}, Id)
    $kept.Add($ordered[0]) | Out-Null
    for ($i = 1; $i -lt $ordered.Count; $i++) {
        $c = $ordered[$i]
        $skipped.Add([PSCustomObject]@{
            Id = $c.id
            Source = $c.source
            Subsystem = $c.subsystem
            Intent = $c.intent
            Route = $c.route
            State = $c.state
            Handler = $c.handlerType
            SafeReadOnly = [bool]$c.safeReadOnly
            Preconditions = @($c.preconditions)
            Status = 'Skipped'
            Reason = "Alternative route '$($c.alternativeGroup)' kept by '$($ordered[0].id)' (priority $($ordered[0].priority))"
            ExitCode = $null
            DurationMs = 0
        }) | Out-Null
    }
}
foreach ($c in ($selected | Where-Object { -not $_.alternativeGroup })) { $kept.Add($c) | Out-Null }

$results = New-Object System.Collections.Generic.List[object]
foreach ($r in $skipped) { $results.Add($r) }
foreach ($comp in $kept) {
    $r = Invoke-LabComponent -Component $comp -Context $context -Root $LabRoot -LiveExecution ([bool]$Execute)
    $results.Add($r)
}

$logLine = [PSCustomObject]@{
    TimestampUtc = (Get-Date).ToUniversalTime().ToString('o')
    Execute = [bool]$Execute
    IncludeLabSetup = [bool]$IncludeLabSetup
    ComponentIds = $ComponentIds
    Results = $results
}
$logFile = Join-Path $LogsDir ('orchestrator-{0}.jsonl' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$logJson = $logLine | ConvertTo-Json -Depth 20
Add-Content -LiteralPath $logFile -Value $logJson -Encoding UTF8

if ($Json) {
    $payload = @{ ok = $true; context = $context; results = $results }
    if ($Out) { $payload | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Out -Encoding UTF8 }
    else { $payload | ConvertTo-Json -Depth 20 }
}
else {
    $results | Format-Table Id,Status,Route,ExitCode,DurationMs,Reason -AutoSize -Wrap
    Write-Host ''
    Write-Host ("Executed {0} component(s): {1} ok/skipped, {2} failed" -f $results.Count, @($results | Where-Object { $_.Status -in @('Executed','Built','DryRunReady','ReferenceOnly','NotExecutable') }).Count, @($results | Where-Object { $_.Status -in @('Failed','BuildFailed','MissingArtifact') }).Count) -ForegroundColor Cyan
    Write-Host "Log: $logFile" -ForegroundColor DarkGray
}

if ($Execute -and @($results | Where-Object { $_.Status -in @('Failed','BuildFailed','MissingArtifact') }).Count -gt 0) { exit 1 }
exit 0