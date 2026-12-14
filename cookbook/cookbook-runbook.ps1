<#
.SYNOPSIS
    Generated Cookbook runbook (safe by default).

.DESCRIPTION
    Dry-run unless -Execute -Yes. Setup scripts that restart the computer are
    skipped unless -AllowRestart. Exploitation commands require -Exploit.

.EXAMPLE
    .\cookbook-runbook.ps1

.EXAMPLE
    .\cookbook-runbook.ps1 -Execute -Yes -AllowRestart

.EXAMPLE
    .\cookbook-runbook.ps1 -Execute -Yes -Exploit
#>
[CmdletBinding()]
param(
    [switch]$Execute,
    [switch]$Yes,
    [switch]$AllowRestart,
    [switch]$Exploit
)

$ErrorActionPreference = 'Stop'
$Playbooks = Join-Path $PSScriptRoot 'cookbook-playbooks.json'
if (-not (Test-Path -LiteralPath $Playbooks)) { throw "Missing $Playbooks" }
$data = Get-Content -LiteralPath $Playbooks -Raw | ConvertFrom-Json

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Write-Section {
    param([string]$Text)
    Write-Host ''
    Write-Host ('=' * 78) -ForegroundColor Cyan
    Write-Host $Text -ForegroundColor Cyan
    Write-Host ('=' * 78) -ForegroundColor Cyan
}

function Invoke-Commands {
    param([string[]]$Commands, [string]$Label)
    if (-not $Commands -or $Commands.Count -eq 0) { return }
    Write-Host "[+] $Label" -ForegroundColor Green
    foreach ($cmd in $Commands) {
        if ($Execute -and $Yes) {
            Write-Host "    >>> $cmd" -ForegroundColor Yellow
            try {
                Invoke-Expression $cmd
            }
            catch {
                Write-Host "    [!] failed: $($_.Exception.Message)" -ForegroundColor Red
            }
        }
        else {
            Write-Host "    MANUAL: $cmd" -ForegroundColor DarkGray
        }
    }
}

function Invoke-SetupScript {
    param([string]$ScriptPath, [string]$FixedPath)
    $path = $ScriptPath
    if ($FixedPath -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot $FixedPath))) {
        $path = $FixedPath
    }
    if (-not $path) { return }
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $path))) {
        Write-Host "    [!] missing setup script: $path" -ForegroundColor Red
        return
    }
    $full = Join-Path $PSScriptRoot $path
    $restarts = Select-String -LiteralPath $full -Pattern 'Restart-Computer' -SimpleMatch -ErrorAction SilentlyContinue
    if ($restarts -and -not $AllowRestart) {
        Write-Host "    [SKIP] $path restarts the computer; use -AllowRestart" -ForegroundColor Yellow
        return
    }
    if ($Execute -and $Yes) {
        Write-Host "    >>> executing $path" -ForegroundColor Yellow
        try {
            & $full
        }
        catch {
            Write-Host "    [!] setup failed: $($_.Exception.Message)" -ForegroundColor Red
        }
    }
    else {
        Write-Host "    MANUAL: run $path" -ForegroundColor DarkGray
    }
}

Write-Section 'Windows Local Privilege Escalation Cookbook — generated runbook'
if (-not (Test-Admin)) {
    Write-Host '[!] This runbook should be run from an elevated PowerShell for setup steps.' -ForegroundColor Yellow
}
Write-Host "    Execute: $Execute  Yes: $Yes  AllowRestart: $AllowRestart  Exploit: $Exploit" -ForegroundColor DarkGray

foreach ($t in @($data.techniques)) {
    Write-Section $t.name
    Write-Host "    Category: $($t.category) | Severity: $($t.severity) | Documented: $($t.documented)" -ForegroundColor DarkGray
    if (-not $t.documented) {
        Write-Host '    [!] Incomplete/image-only entry; manual review required.' -ForegroundColor Yellow
    }

    if ($t.setupScript) {
        Invoke-SetupScript -ScriptPath $t.setupScript -FixedPath (Get-PropValue $t 'fixedScript' '')
    }
    Invoke-Commands -Commands $t.setup -Label 'Setup steps'
    Invoke-Commands -Commands $t.enumeration -Label 'Enumeration'
    if ($Exploit -and $Execute -and $Yes) {
        Invoke-Commands -Commands $t.exploitation -Label 'Exploitation (EXPLICIT)'
    }
    else {
        Write-Host '[+] Exploitation commands (run manually only with authorization):' -ForegroundColor Green
        foreach ($cmd in @($t.exploitation)) {
            Write-Host "    MANUAL: $cmd" -ForegroundColor DarkGray
        }
    }
    Write-Host "[+] Mitigation: $($t.mitigation)" -ForegroundColor DarkGray
}

Write-Section 'Done'
