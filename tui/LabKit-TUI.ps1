<#
.SYNOPSIS
    LabKit console TUI / orchestrator.

.DESCRIPTION
    Dependency-free PowerShell menu for the PrivFu-LabKit workspace:
      1) Scan targets (read-only)
      2) Show latest scan / findings
      3) Select PrivFu components
      4) Select cookbook techniques
      5) Generate plan / runbook (dry-run preview)
      6) Execute runbook (requires EXECUTE; non-safe requires LAB SETUP)
      7) Cookbook import / verify / build
      8) Build projects
      9) Tools / extra enumeration
     10) Prerequisites (check / dry-run / install)
     11) Show logs / status
      0) Exit

    Safety:
      * Scan, plan, import, verify, build, and prerequisites check are read-only / dry-run.
      * Execute requires explicit typing of EXECUTE and a confirmation.
      * Lab setup / non-safe components additionally require typing LAB SETUP.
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
$TestPrereqs = Join-Path $Root 'bin/tools/build/Test-LabPrerequisites.ps1'
$InstallPrereqs = Join-Path $Root 'bin/tools/build/Install-LabPrerequisites.ps1'
$BuildCookbook = Join-Path $Root 'bin/tools/build/Build-Cookbook.ps1'

function Write-Log {
    param([string]$Message)
    $line = '{0} {1}' -f (Get-Date -Format 's'), $Message
    Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
}

function Get-LatestScan {
    $dir = Join-Path $OutDir 'scans'
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Get-LatestSelection {
    $dir = Join-Path $OutDir 'selections'
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    Get-ChildItem -LiteralPath $dir -Filter '*.json' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending
}

function Get-LatestRunbook {
    $dir = Join-Path $OutDir 'runbooks'
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    Get-ChildItem -LiteralPath $dir -Filter '*.ps1' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 3
}

function Test-Admin {
    if ($PSVersionTable.PSEdition -eq 'Desktop') {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($id)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    # Non-Windows: not elevated in Windows sense
    return $false
}

function Get-LabState {
    $state = @{
        Platform = if ($PSVersionTable.PSEdition -eq 'Desktop') { 'Windows' } else { 'Linux' }
        User = $env:USERNAME
        Elevated = $(Test-Admin)
        Mode = 'DRY-RUN / SAFE DEFAULT'
        LatestScan = $null
        ScanFindings = 0
        SelectedCount = 0
        RunbookPath = $null
        Blockers = 0
    }

    # Latest scan
    $latestScan = Get-LatestScan
    if ($latestScan) {
        $state.LatestScan = $latestScan.Name
        $scanMd = Join-Path $latestScan.FullName 'scan.md'
        if (Test-Path -LiteralPath $scanMd) {
            $content = Get-Content -LiteralPath $scanMd -TotalCount 200
            if ($content -match '(\d+) finding') { $state.ScanFindings = [int]$matches[1] }
        }
    }

    # Selected components count
    $sels = Get-LatestSelection
    if ($sels.Count -gt 0) {
        $state.SelectedCount = ($sels | Select-Object -First 1 | ForEach-Object {
            $data = Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json
            if ($data.targets) { $data.targets.Count } else { 0 }
        })
    }

    # Latest runbook
    $rbs = Get-LatestRunbook
    if ($rbs.Count -gt 0) {
        $state.RunbookPath = $rbs[0].FullName
    }

    # Blockers from latest verification log
    $verDir = Join-Path $OutDir 'logs'
    if (Test-Path -LiteralPath $verDir) {
        $latestVer = Get-ChildItem -LiteralPath $verDir -Filter 'verification-*.md' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($latestVer) {
            $verContent = Get-Content -LiteralPath $latestVer.FullName -Raw
            if ($verContent -match 'Issues:\s*(\d+)') { $state.Blockers = [int]$matches[1] }
        }
    }

    return $state
}

function Show-StatusBanner {
    Clear-Host
    $state = Get-LabState
    $elevatedLabel = if ($state.Elevated) { 'ELEVATED' } else { 'STANDARD' }
    $platformLabel = $state.Platform

    Write-Host '======================================================================' -ForegroundColor Cyan
    Write-Host '                     PrivFu + Cookbook  LabKit' -ForegroundColor Cyan
    Write-Host '======================================================================' -ForegroundColor Cyan
    Write-Host " Host:       $($env:COMPUTERNAME) | User: $($state.User) | Platform: $platformLabel | Elevation: $elevatedLabel"
    Write-Host " Mode:       $($state.Mode)"
    Write-Host " Safety:     scan/plan/import/verify/build/prereqs are read-only; execute requires EXECUTE; non-safe requires LAB SETUP" -ForegroundColor Yellow
    Write-Host '----------------------------------------------------------------------' -ForegroundColor Cyan
    Write-Host '                     ASCII SKULL' -ForegroundColor Magenta
    $skullArt = @'
.o oOOOOOOOo                                            OOOo
   Ob.OOOOOOOo  OOOo.      oOOo.                      .adOOOOOOO
   OboO"""""""""""".OOo. .oOOOOOo.    OOOo.oOOOOOo.."""""""""'OO
   OOP.oOOOOOOOOOOO "POOOOOOOOOOOo.   `"OOOOOOOOOP,OOOOOOOOOOOB'
   `O'OOOO'     `OOOOo"OOOOOOOOOOO` .adOOOOOOOOO"oOOO'    `OOOOo
   .OOOO'            `OOOOOOOOOOOOOOOOOOOOOOOOOO'            `OO
   OOOOO                 '"OOOOOOOOOOOOOOOO"`                oOO
  oOOOOOba.                .adOOOOOOOOOOba               .adOOOOo.
 oOOOOOOOOOOOOOba.    .adOOOOOOOOOO@^OOOOOOOba.     .adOOOOOOOOOOOO
OOOOOOOOOOOOOOOOO.OOOOOOOOOOOOOO"`  '"OOOOOOOOOOOOO.OOOOOOOOOOOOOO
"OOOO"       "YOoOOOOMOIONODOO"`  .   '"OOROAOPOEOOOoOY"     "OOO"
   Y           'OOOOOOOOOOOOOO: .oOOo. :OOOOOOOOOOO?'         :`
   :            .oO%OOOOOOOOOOo.OOOOOO.oOOOOOOOOOOOO?         .
   .            oOOP"%OOOOOOOOoOOOOOOO?oOOOOO?OOOO"OOo
                '%o  OOOO"%OOOO%"%OOOOO"OOOOOO"OOO':
                     `$"  `OOOO' `O"Y ' `OOOO'  o             .
   .                  .     OP"          : o     .
                             :
                             .
------------------------------------------------
Thank you for visiting https://asciiart.website/
This ASCII pic can be found at
https://asciiart.website/art/4839
'@
    Write-Host $skullArt -ForegroundColor DarkGray
    Write-Host '----------------------------------------------------------------------' -ForegroundColor Cyan
    Write-Host '                     ASCIIART.WEBSITE' -ForegroundColor Magenta
    $figletArt = @'
 __        ___       ____       _       _____ _   _ 
 \ \      / (_)_ __ |  _ \ _ __(_)_   _|  ___| | | |
  \ \ /\ / /| | '_ \| |_) | '__| \ \ / / |_  | | | |
   \ V  V / | | | | |  __/| |  | |\ V /|  _| | |_| |
    \_/\_/  |_|_| |_|_|   |_|  |_| \_/ |_|    \___/ 
                                                    
------------------------------------------------
Thank you for visiting https://asciiart.website/
This ASCII pic can be found at
https://asciiart.website/figlet.php
'@
    Write-Host $figletArt -ForegroundColor DarkGray
    Write-Host '----------------------------------------------------------------------' -ForegroundColor Cyan
    Write-Host " Latest scan: $($state.LatestScan ?? '(none — run option 1)')  (findings: $($state.ScanFindings))" -ForegroundColor Green
    Write-Host " Selected components: $($state.SelectedCount)  (run option 3/4)" -ForegroundColor Green
    Write-Host " Active runbook: $($state.RunbookPath ?? '(none — run option 5)')" -ForegroundColor Green
    Write-Host " Blockers (verification issues): $($state.Blockers)" -ForegroundColor $(if ($state.Blockers -gt 0) { 'Red' } else { 'Green' })
    Write-Host '======================================================================' -ForegroundColor Cyan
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

function Confirm-LabSetup {
    param([string]$Prompt = 'Non-safe components selected. Type LAB SETUP to proceed with lab setup/mutation actions')
    $answer = Read-Host "$Prompt (type LAB SETUP; anything else aborts)"
    return ($answer -ceq 'LAB SETUP')
}

function Show-LatestScan {
    $latest = Get-LatestScan
    if (-not $latest) { Write-Host 'No scans found. Run option 1 first.' -ForegroundColor Yellow; return }
    Write-Host "Latest scan: $($latest.FullName)" -ForegroundColor Green
    $md = Join-Path $latest.FullName 'scan.md'
    if (Test-Path -LiteralPath $md) {
        Get-Content -LiteralPath $md -TotalCount 150 | ForEach-Object { Write-Host $_ }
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
            Native = $_.native
            Driver = $_.driver
        }
    })
    $rows | Format-Table -AutoSize | Out-String -Width 4096 | Write-Host
    Write-Host 'Enter tool names (comma-separated) or A for all runnable (excludes compile-only/native/driver).'
    $pick = Read-Host 'Selection'
    if ([string]::IsNullOrWhiteSpace($pick)) { return }
    $tools = if ($pick -ieq 'A') {
        @($rows | Where-Object { $_.Runnable -and -not $_.CompileOnly -and -not $_.Native -and -not $_.Driver } | ForEach-Object { $_.Name })
    }
    else {
        @($pick -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }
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
        [pscustomobject]@{ Id = $_.id; Name = $_.name; Documented = $_.documented; SetupScript = $_.setupScript }
    })
    $rows | Format-Table -AutoSize | Out-String -Width 4096 | Write-Host
    Write-Host 'Enter technique ids (comma-separated) or A for all.'
    $pick = Read-Host 'Selection'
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

    # PrivFu plan
    $selDir = Join-Path $OutDir 'selections'
    $latestSel = Get-ChildItem -LiteralPath $selDir -Filter 'privfu-selection-*.json' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latestSel) {
        $out = Join-Path $OutDir ('runbooks/privfu-runbook-{0}.ps1' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
        Write-Host "Generating PrivFu plan from $($latestSel.Name)..." -ForegroundColor Green
        $code = Invoke-Ps -Script $PrivFuAuto -Arguments @('-Root',$PrivFuRoot,'-Command','plan','-Selection',$latestSel.FullName,'-Out',$out)
        if ($code -eq 0) { Write-Host "PrivFu runbook: $out" -ForegroundColor Green }
    }
    else { Write-Host 'No PrivFu selection found; run option 3 first.' -ForegroundColor Yellow }

    # Cookbook runbook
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

    # Check if any selected components are non-safe
    $selData = Get-Content -LiteralPath $latestSel.FullName -Raw | ConvertFrom-Json
    $hasNonSafe = $false
    if ($selData.targets) {
        foreach ($t in $selData.targets) {
            # Query inventory for safeReadOnly
            $inv = & pwsh -NoProfile -File $PrivFuAuto -Root $PrivFuRoot -Command targets -Json 2>$null | ConvertFrom-Json
            $tool = $inv | Where-Object { $_.name -eq $t.tool } | Select-Object -First 1
            if ($tool -and $tool.safeReadOnly -ne $true) { $hasNonSafe = $true; break }
        }
    }

    if ($hasNonSafe) {
        Write-Host 'WARNING: Selection contains non-safe (lab setup/mutation) components.' -ForegroundColor Yellow
        if (-not (Confirm-LabSetup)) { Write-Host 'Aborted.' -ForegroundColor Yellow; return }
    }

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
            $code = Invoke-Ps -Script $BuildCookbook -Arguments @('-Configuration','Release')
            if ($code -eq 0) { Write-Host 'Build complete.' -ForegroundColor Green }
            else { Write-Host "[!] Build failed (exit $code)." -ForegroundColor Red }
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

function Invoke-Prerequisites {
    if (-not (Test-Path -LiteralPath $TestPrereqs)) { Write-Host "[!] Missing Test-LabPrerequisites.ps1" -ForegroundColor Red; return }
    if (-not (Test-Path -LiteralPath $InstallPrereqs)) { Write-Host "[!] Missing Install-LabPrerequisites.ps1" -ForegroundColor Red; return }

    Write-Host 'Prerequisites actions: c=check (read-only), d=dry-run, i=install' -ForegroundColor Cyan
    Write-Host '  check:    full read-only verification (exit 1 if required missing)'
    Write-Host '  dry-run:  same as check but with installation plan preview'
    Write-Host '  install:  actual installation (requires elevation, Windows, -OfflinePath or -AllowDownload)' -ForegroundColor Yellow
    $action = Read-Host 'Choose'
    switch ($action) {
        'c' {
            Write-Host 'Running prerequisite check...' -ForegroundColor Green
            $code = Invoke-Ps -Script $TestPrereqs -Arguments @()
        }
        'd' {
            Write-Host 'Running prerequisite dry-run (install plan)...' -ForegroundColor Green
            $code = Invoke-Ps -Script $InstallPrereqs -Arguments @('-DryRun')
        }
        'i' {
            Write-Host 'LIVE INSTALLATION MODE. Requires elevated PowerShell on Windows.' -ForegroundColor Yellow
            Write-Host 'Use -OfflinePath for air-gapped or -AllowDownload for Microsoft URLs.' -ForegroundColor Yellow
            if (-not (Confirm-Execute 'Type EXECUTE to run live prerequisite installation')) { Write-Host 'Aborted.' -ForegroundColor Yellow; return }
            $code = Invoke-Ps -Script $InstallPrereqs -Arguments @('-Install')
        }
        default { Write-Host 'Unknown action.' -ForegroundColor Yellow }
    }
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
        Get-Content -LiteralPath $latestLog.FullName -Tail 50
    }
}

function Show-Menu {
    Write-Host ''
    Write-Host '1) Scan targets (read-only)' -ForegroundColor White
    Write-Host '2) Show latest scan / findings' -ForegroundColor White
    Write-Host '3) Select PrivFu components' -ForegroundColor White
    Write-Host '4) Select cookbook techniques' -ForegroundColor White
    Write-Host '5) Generate plan / runbook (dry-run preview)' -ForegroundColor White
    Write-Host '6) Execute runbook (requires EXECUTE; non-safe requires LAB SETUP)' -ForegroundColor Yellow
    Write-Host '7) Cookbook import / verify / build' -ForegroundColor White
    Write-Host '8) Build projects' -ForegroundColor White
    Write-Host '9) Tools / extra enumeration' -ForegroundColor White
    Write-Host '10) Prerequisites (check / dry-run / install)' -ForegroundColor White
    Write-Host '11) Show logs / status' -ForegroundColor White
    Write-Host '0) Exit' -ForegroundColor White
    Write-Host ''
}

if ($AutoScan) {
    Show-StatusBanner
    Invoke-Scan | Out-Null
    exit 0
}

while ($true) {
    Show-StatusBanner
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
        '8' { Invoke-Ps -Script $BuildCookbook -Arguments @('-Configuration','Release') | Out-Null; Read-Host 'Press Enter to continue' | Out-Null }
        '9' { Show-Tools; Read-Host 'Press Enter to continue' | Out-Null }
        '10' { Invoke-Prerequisites; Read-Host 'Press Enter to continue' | Out-Null }
        '11' { Show-Logs; Read-Host 'Press Enter to continue' | Out-Null }
        '0' { Write-Host 'Goodbye.' -ForegroundColor Cyan; exit 0 }
        default { Write-Host 'Invalid choice.' -ForegroundColor Yellow }
    }
}