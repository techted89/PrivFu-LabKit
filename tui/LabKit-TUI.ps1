<#
.SYNOPSIS
    LabKit console TUI / orchestrator.

.DESCRIPTION
    Dependency-free PowerShell menu for the PrivFu-LabKit workspace:
      1) Scan targets (read-only)
      2) Show latest scan / findings
      3) Select PrivFu components
      4) Select cookbook techniques
      5) Generate plan/runbook
      6) Execute runbook (dry-run by default; requires typing EXECUTE)
      7) Cookbook import/verify
      8) Build projects
      9) Tools/extra enumeration
     10) Show logs/status
      0) Exit

    Safety:
      * Scan and plan are read-only / dry-run.
      * Execute requires explicit typing of EXECUTE and a confirmation.
      * Lab setup is intentionally not executed from this menu; use the
        documented fixed scripts manually or with your own orchestration.
      * Windows-specific tools/actions require Windows; Linux can run the
        scanner/planner where PowerShell cmdlets permit.

.PARAMETER AutoScan
    Run one read-only scan and exit (hands-off mode).

.PARAMETER OutDir
    Base directory for scans/runbooks. Defaults to <root>/automation.

.EXAMPLE
    .\LabKit-TUI.ps1

.EXAMPLE
    .\LabKit-TUI.ps1 -AutoScan
#>
[CmdletBinding()]
param(
    [switch]$AutoScan,
    [string]$OutDir = ''
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $Root 'automation' }
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path
$LogsDir = Join-Path $OutDir 'logs'
if (-not (Test-Path -LiteralPath $LogsDir)) { New-Item -ItemType Directory -Path $LogsDir -Force | Out-Null }
$LogFile = Join-Path $LogsDir ('tui-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

$PrivFuRoot = Join-Path (Split-Path -Path $Root -Parent) 'PrivFu'
$CookbookRoot = Join-Path $Root 'cookbook'
$PrivFuAuto = Join-Path $Root 'bin/windows-x64/PrivFu-Automation.ps1'
$CookbookAuto = Join-Path $Root 'bin/windows-x64/Cookbook-Automation.ps1'
$Scanner = Join-Path $Root 'System/LabKit-Scan.ps1'


function Write-Log {
    param([string]$Message)
    $line = '{0} {1}' -f (Get-Date -Format 's'), $Message
    Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
}

function Show-Banner {
    Clear-Host
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host '              PrivFu + Cookbook  LabKit' -ForegroundColor Cyan
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host " Root:       $Root"
    Write-Host " PrivFu:     $PrivFuRoot"
    Write-Host " Cookbook:   $CookbookRoot"
    Write-Host " Scans:      $OutDir/scans"
    Write-Host " Logs:       $LogsDir"
    Write-Host ' Safety:     scan/plan are read-only; execute requires EXECUTE' -ForegroundColor Yellow
    Write-Host '============================================================' -ForegroundColor Cyan
}

function Invoke-Ps {
    param([string]$Script, [string[]]$Arguments)
    if (-not (Test-Path -LiteralPath $Script)) {
        Write-Host "[!] Missing script: $Script" -ForegroundColor Red
        return 1
    }
    Write-Host "> pwsh -File `"$Script`" $($Arguments -join ' ')" -ForegroundColor DarkGray
    $output = & pwsh -NoProfile -File $Script @Arguments 2>&1
    $code = $LASTEXITCODE
    foreach ($line in @($output)) { Write-Host $line }
    Write-Log "exit=$code script=$Script args=$($Arguments -join ';')"
    return $code
}

function Confirm-Execute {
    param([string]$Prompt = 'Type EXECUTE to run live actions')
    $answer = Read-Host "$Prompt (type EXECUTE; anything else aborts)"
    return ($answer -ceq 'EXECUTE')
}

function Get-LatestScan {
    $dir = Join-Path $OutDir 'scans'
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Show-LatestScan {
    $latest = Get-LatestScan
    if (-not $latest) { Write-Host 'No scans found. Run option 1 first.' -ForegroundColor Yellow; return }
    Write-Host "Latest scan: $($latest.FullName)" -ForegroundColor Green
    $md = Join-Path $latest.FullName 'scan.md'
    if (Test-Path -LiteralPath $md) {
        Get-Content -LiteralPath $md -TotalCount 120 | ForEach-Object { Write-Host $_ }
    }
    else {
        Get-ChildItem -LiteralPath $latest.FullName -File | ForEach-Object { Write-Host "  $($_.Name)" }
    }
}

function Invoke-Scan {
    param([switch]$NoTools)
    Write-Host 'Running read-only scan...' -ForegroundColor Green
    $scanOut = Join-Path $OutDir ('scans/' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $args = @('-OutDir', $scanOut)
    if ($NoTools) { $args += '-NoTools' }
    $code = Invoke-Ps -Script $Scanner -Arguments $args
    if ($code -eq 0) {
        $latest = Get-LatestScan
        if ($latest) { Write-Host "Report: $($latest.FullName)/scan.md" -ForegroundColor Green }
    }
    else { Write-Host "[!] Scan exited $code" -ForegroundColor Red }
    return $code
}

function Get-PrivFuTargets {
    if (-not (Test-Path -LiteralPath $PrivFuAuto)) {
        Write-Host "[!] Missing PrivFu automation wrapper: $PrivFuAuto" -ForegroundColor Red
        return @()
    }
    $json = & pwsh -NoProfile -File $PrivFuAuto -Root $PrivFuRoot -Command targets -Json 2>$null
    if ($json) { return ($json | ConvertFrom-Json) }
    return @()
}

function Select-PrivFuComponents {
    Write-Host 'Loading PrivFu targets...' -ForegroundColor Green
    $targets = Get-PrivFuTargets
    if (-not $targets -or @($targets).Count -eq 0) {
        Write-Host 'No targets returned. Check PrivFu-Automation.ps1 -Command targets.' -ForegroundColor Yellow
        return
    }
    $rows = @($targets | ForEach-Object {
        [pscustomobject]@{
            Name = $_.name
            Section = $_.section
            Status = $_.status
            Runnable = $_.runnable
            CompileOnly = $_.compileOnly
        }
    })
    $rows | Format-Table -AutoSize | Out-String -Width 4096 | Write-Host
    $pick = Read-Host 'Enter tool names (comma-separated) or A for all runnable'
    if ([string]::IsNullOrWhiteSpace($pick)) { return }
    $tools = if ($pick -ieq 'A') { @($rows | Where-Object { $_.Runnable -and -not $_.CompileOnly } | ForEach-Object { $_.Name }) }
             else { @($pick -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    if ($tools.Count -eq 0) { Write-Host 'No selection.' -ForegroundColor Yellow; return }
    $selDir = Join-Path $OutDir 'selections'
    if (-not (Test-Path -LiteralPath $selDir)) { New-Item -ItemType Directory -Path $selDir -Force | Out-Null }
    $sel = Join-Path $selDir ('privfu-selection-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $code = Invoke-Ps -Script $PrivFuAuto -Arguments @('-Root',$PrivFuRoot,'-Command','select','-Tool',($tools -join ','),'-Out',$sel)
    if ($code -eq 0) { Write-Host "Selection saved: $sel" -ForegroundColor Green }
}

function Select-CookbookTechniques {
    $pb = Join-Path $CookbookRoot 'cookbook-playbooks.json'
    if (-not (Test-Path -LiteralPath $pb)) { Write-Host 'Missing cookbook-playbooks.json; run option 7 first.' -ForegroundColor Yellow; return }
    $data = Get-Content -LiteralPath $pb -Raw | ConvertFrom-Json
    $rows = @($data.techniques | ForEach-Object {
        [pscustomobject]@{ Id = $_.id; Name = $_.name; Documented = $_.documented; Script = $_.setupScript }
    })
    $rows | Format-Table -AutoSize | Out-String -Width 4096 | Write-Host
    $pick = Read-Host 'Enter technique ids (comma-separated) or A for all'
    if ([string]::IsNullOrWhiteSpace($pick)) { return }
    $selected = if ($pick -ieq 'A') { @($rows | ForEach-Object { $_.Id }) }
                else { @($pick -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    if ($selected.Count -eq 0) { Write-Host 'No selection.' -ForegroundColor Yellow; return }
    $selDir = Join-Path $OutDir 'selections'
    if (-not (Test-Path -LiteralPath $selDir)) { New-Item -ItemType Directory -Path $selDir -Force | Out-Null }
    $sel = Join-Path $selDir ('cookbook-selection-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $filtered = $data.PSObject.Copy()
    $filtered.techniques = @($data.techniques | Where-Object { $selected -contains $_.id })
    Set-Content -LiteralPath $sel -Value (ConvertTo-Json -InputObject $filtered -Depth 20) -Encoding UTF8
    Write-Host "Cookbook selection saved: $sel" -ForegroundColor Green
}

function Generate-Plan {
    if (-not (Test-Path -LiteralPath $PrivFuAuto)) { Write-Host "[!] Missing PrivFu automation wrapper: $PrivFuAuto" -ForegroundColor Red; return }
    if (-not (Test-Path -LiteralPath $CookbookAuto)) { Write-Host "[!] Missing Cookbook automation wrapper: $CookbookAuto" -ForegroundColor Red; return }
    $selDir = Join-Path $OutDir 'selections'
    $latestSel = Get-ChildItem -LiteralPath $selDir -Filter '*.json' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latestSel) {
        $out = Join-Path $OutDir ('runbooks/privfu-runbook-{0}.ps1' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
        Write-Host "Generating plan from $($latestSel.Name)..." -ForegroundColor Green
        $code = Invoke-Ps -Script $PrivFuAuto -Arguments @('-Root',$PrivFuRoot,'-Command','plan','-Selection',$latestSel.FullName,'-Out',$out)
        if ($code -eq 0) { Write-Host "Runbook: $out" -ForegroundColor Green }
    }
    else { Write-Host 'No PrivFu selection found; run option 3 first.' -ForegroundColor Yellow }

    $rbDir = Join-Path $OutDir 'runbooks'
    if (-not (Test-Path -LiteralPath $rbDir)) { New-Item -ItemType Directory -Path $rbDir -Force | Out-Null }
    Write-Host 'Generating cookbook artifacts/runbook...' -ForegroundColor Green
    $code = Invoke-Ps -Script $CookbookAuto -Arguments @('-Action','import','-Root',$CookbookRoot,'-Out',$rbDir)
    if ($code -eq 0) {
        $rb = Join-Path $rbDir 'cookbook-runbook.ps1'
        Write-Host "Cookbook runbook: $rb" -ForegroundColor Green
    }
}

function Execute-Runbook {
    $selDir = Join-Path $OutDir 'selections'
    $latestSel = Get-ChildItem -LiteralPath $selDir -Filter 'privfu-selection-*.json' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $latestSel) { Write-Host 'No PrivFu selection found. Nothing to execute.' -ForegroundColor Yellow; return }
    Write-Host 'This will execute selected PrivFu targets. Review the selection first.' -ForegroundColor Yellow
    $latestSel | Select-Object -ExpandProperty FullName | Write-Host
    if (-not (Confirm-Execute 'Type EXECUTE to execute live PrivFu targets')) { Write-Host 'Aborted.' -ForegroundColor Yellow; return }
    $code = Invoke-Ps -Script $PrivFuAuto -Arguments @('-Root',$PrivFuRoot,'-Command','run','-Selection',$latestSel.FullName,'-Execute','-Yes','-ContinueOnError')
    if ($code -eq 0) { Write-Host 'Execution finished.' -ForegroundColor Green }
    else { Write-Host "[!] Execution exited $code" -ForegroundColor Red }
}

function Invoke-Cookbook {
    if (-not (Test-Path -LiteralPath $CookbookAuto)) { Write-Host "[!] Missing Cookbook automation wrapper: $CookbookAuto" -ForegroundColor Red; return }
    $cookOut = Join-Path $OutDir 'runbooks'
    if (-not (Test-Path -LiteralPath $cookOut)) { New-Item -ItemType Directory -Path $cookOut -Force | Out-Null }
    Write-Host 'Cookbook actions: i=import, v=verify, b=build' -ForegroundColor Cyan
    $action = Read-Host 'Choose'
    switch ($action) {
        'i' {
            $code = Invoke-Ps -Script $CookbookAuto -Arguments @('-Action','import','-Root',$CookbookRoot,'-Out',$cookOut)
            if ($code -eq 0) { Write-Host 'Cookbook import complete.' -ForegroundColor Green }
        }
        'v' {
            $code = Invoke-Ps -Script $CookbookAuto -Arguments @('-Action','verify','-Root',$CookbookRoot,'-Out',$cookOut)
            if ($code -eq 0) { Write-Host 'Cookbook verification passed.' -ForegroundColor Green }
            else { Write-Host "[!] Verification reported issues (exit $code)." -ForegroundColor Yellow }
        }
        'b' {
            $build = Join-Path $Root 'bin/tools/build/Build-Cookbook.ps1'
            if (-not (Test-Path -LiteralPath $build)) { $build = Join-Path $CookbookRoot 'Build/Build-Cookbook.ps1' }
            $code = Invoke-Ps -Script $build -Arguments @('-Configuration','Release')
            if ($code -eq 0) { Write-Host 'Build complete.' -ForegroundColor Green }
        }
        default { Write-Host 'Unknown action.' -ForegroundColor Yellow }
    }
}

function Show-Tools {
    Write-Host 'LabKit tools and helpers:' -ForegroundColor Green
    Get-ChildItem -LiteralPath (Join-Path $Root 'bin/tools') -Recurse -File -ErrorAction SilentlyContinue |
        Select-Object -First 200 | ForEach-Object { Write-Host "  $($_.FullName)" }
    Write-Host ''
    Write-Host 'Cookbook scripts:' -ForegroundColor Green
    Get-ChildItem -LiteralPath (Join-Path $CookbookRoot 'Scripts') -Filter *.ps1 -ErrorAction SilentlyContinue |
        ForEach-Object { Write-Host "  $($_.Name)" }
    Write-Host ''
    Write-Host 'Fixed helpers:' -ForegroundColor Green
    Get-ChildItem -LiteralPath (Join-Path $Root 'bin/tools/fixed') -Filter *.ps1 -ErrorAction SilentlyContinue |
        ForEach-Object { Write-Host "  $($_.Name)" }
}

function Show-Logs {
    Write-Host 'Recent scans:' -ForegroundColor Green
    Get-ChildItem -LiteralPath (Join-Path $OutDir 'scans') -Directory -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 10 | ForEach-Object { Write-Host "  $($_.FullName)" }
    Write-Host ''
    Write-Host 'Recent logs:' -ForegroundColor Green
    Get-ChildItem -LiteralPath $LogsDir -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 10 | ForEach-Object { Write-Host "  $($_.FullName)" }
    Write-Host ''
    $latestLog = Get-ChildItem -LiteralPath $LogsDir -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latestLog) {
        Write-Host "Tail: $($latestLog.FullName)" -ForegroundColor DarkGray
        Get-Content -LiteralPath $latestLog.FullName -Tail 40
    }
}

function Show-Menu {
    Write-Host ''
    Write-Host '1) Scan targets (read-only)' -ForegroundColor White
    Write-Host '2) Show latest scan / findings' -ForegroundColor White
    Write-Host '3) Select PrivFu components' -ForegroundColor White
    Write-Host '4) Select cookbook techniques' -ForegroundColor White
    Write-Host '5) Generate plan / runbook' -ForegroundColor White
    Write-Host '6) Execute runbook (requires EXECUTE)' -ForegroundColor Yellow
    Write-Host '7) Cookbook import / verify / build' -ForegroundColor White
    Write-Host '8) Build projects' -ForegroundColor White
    Write-Host '9) Tools / extra enumeration' -ForegroundColor White
    Write-Host '10) Show logs / status' -ForegroundColor White
    Write-Host '0) Exit' -ForegroundColor White
    Write-Host ''
}

if ($AutoScan) {
    Show-Banner
    Invoke-Scan | Out-Null
    exit 0
}

while ($true) {
    Show-Banner
    Show-Menu
    $choice = Read-Host 'Choice'
    switch ($choice) {
        '1' { Invoke-Scan | Out-Null; Read-Host 'Press Enter to continue' | Out-Null }
        '2' { Show-LatestScan; Read-Host 'Press Enter to continue' | Out-Null }
        '3' { Select-PrivFuComponents; Read-Host 'Press Enter to continue' | Out-Null }
        '4' { Select-CookbookTechniques; Read-Host 'Press Enter to continue' | Out-Null }
        '5' { Generate-Plan; Read-Host 'Press Enter to continue' | Out-Null }
        '6' { Execute-Runbook; Read-Host 'Press Enter to continue' | Out-Null }
        '7' { Invoke-Cookbook; Read-Host 'Press Enter to continue' | Out-Null }
        '8' {
            $build = Join-Path $Root 'bin/tools/build/Build-Cookbook.ps1'
            if (-not (Test-Path -LiteralPath $build)) { $build = Join-Path $CookbookRoot 'Build/Build-Cookbook.ps1' }
            Invoke-Ps -Script $build -Arguments @('-Configuration','Release') | Out-Null
            Read-Host 'Press Enter to continue' | Out-Null
        }
        '9' { Show-Tools; Read-Host 'Press Enter to continue' | Out-Null }
        '10' { Show-Logs; Read-Host 'Press Enter to continue' | Out-Null }
        '0' { Write-Host 'Goodbye.' -ForegroundColor Cyan; exit 0 }
        default { Write-Host 'Invalid choice.' -ForegroundColor Yellow }
    }
}