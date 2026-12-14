<#
.SYNOPSIS
    Fixed lab script for disabling Windows Defender.

.DESCRIPTION
    The upstream TurnOffAV.ps1 writes policy values under
    HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection without
    creating the key, which fails on systems where that policy key does not exist
    (GitHub issue #8). This version creates missing keys and uses -Force, and it
    can skip the restart with -NoRestart.

    WARNING: This is intentionally destructive to endpoint protection. Lab-only.

.NOTES
    Requires local Administrator. Do not run on production systems.
#>
[CmdletBinding()]
param(
    [switch]$NoRestart
)

$ErrorActionPreference = 'Continue'

function Set-DefenderPolicyValue {
    param(
        [string]$Path,
        [string]$Name,
        [object]$Value,
        [string]$Type = 'DWord'
    )
    try {
        if (-not (Test-Path -LiteralPath $Path)) {
            New-Item -Path $Path -Force | Out-Null
        }
        Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type $Type -Force
        Write-Host "[+] Set $Path\$Name = $Value"
    }
    catch {
        Write-Host "[!] Could not set $Path\$Name : $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

Write-Host '[+] Disabling Windows Defender components (lab only)'

try { Set-MpPreference -DisableRealtimeMonitoring $true } catch { Write-Host "[!] Set-MpPreference realtime: $($_.Exception.Message)" -ForegroundColor Yellow }
try { Set-MpPreference -DisableBehaviorMonitoring $true } catch { Write-Host "[!] Set-MpPreference behavior: $($_.Exception.Message)" -ForegroundColor Yellow }
try { Set-MpPreference -DisableBlockAtFirstSeen $true } catch { Write-Host "[!] Set-MpPreference block: $($_.Exception.Message)" -ForegroundColor Yellow }
try { Set-MpPreference -DisableIOAVProtection $true } catch { Write-Host "[!] Set-MpPreference IOAV: $($_.Exception.Message)" -ForegroundColor Yellow }
try { Set-MpPreference -DisablePrivacyMode $true } catch { Write-Host "[!] Set-MpPreference privacy: $($_.Exception.Message)" -ForegroundColor Yellow }
try { Set-MpPreference -DisableIntrusionPreventionSystem $true } catch { Write-Host "[!] Set-MpPreference IPS: $($_.Exception.Message)" -ForegroundColor Yellow }
try { Set-MpPreference -EnableControlledFolderAccess 'Disabled' } catch { Write-Host "[!] Set-MpPreference CFA: $($_.Exception.Message)" -ForegroundColor Yellow }
try { Set-MpPreference -DisableArchiveScanning $true } catch { Write-Host "[!] Set-MpPreference archive: $($_.Exception.Message)" -ForegroundColor Yellow }

$root = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'
Set-DefenderPolicyValue -Path $root -Name 'DisableAntiSpyware' -Value 1
Set-DefenderPolicyValue -Path $root -Name 'DisableAntiVirus' -Value 1

$rtp = "$root\Real-Time Protection"
Set-DefenderPolicyValue -Path $rtp -Name 'DisableBehaviorMonitoring' -Value 1
Set-DefenderPolicyValue -Path $rtp -Name 'DisableOnAccessProtection' -Value 1
Set-DefenderPolicyValue -Path $rtp -Name 'DisableScanOnRealtimeEnable' -Value 1

Write-Host '[+] Defender settings applied.'

if (-not $NoRestart) {
    Write-Host '[!] Restarting in 10 seconds (use -NoRestart to skip).'
    Start-Sleep -Seconds 10
    Restart-Computer -Force
}