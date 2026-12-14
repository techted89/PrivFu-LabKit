<#
.SYNOPSIS
    Fixed lab setup for the Unquoted Service Path scenario.

.DESCRIPTION
    The upstream UnquotedServicePath.ps1 has an unquoted mkdir command on the
    first-run path:
        mkdir C:\Program` Files\Vulnerable` Service1
    which can create unintended paths. This version uses $folderPath and -Force.

.NOTES
    Lab-only. Requires local Administrator.
#>
$global:version = "1.0.1"

$ascii = @"
.____                        .__            .____          ___.     _________       __               
|    |    ____   ____ _____  |  |           |    |   _____ \_ |__  /   _____/ _____/  |_ __ ________  
|    |   /  _ \/  ___/ __  \ |  |    ______ |    |   \__  \ | __ \ \_____  \/ __ \   __\  |  \____ 
|    |__(  <_> )  \___ \___/ |  |__ /_____/ |    |___ / __ \| \_\ \/        \ ___/|  | |  |  /_|_> 
|_______ \____/ \___  >____  /____/         |_______ (____  /___  /_______  /\___  >__| |____/|   __/
        \/          \/     \/                       \/    \/    \/        \/     \/           |__|    

~ Created with <3 by @nickvourd
~ Version: $global:version
~ Type: UnquotedServicePath (fixed)

"@

Write-Host $ascii`n

$folderPath = "C:\Program Files\Vulnerable Service1\"

if (-not (Test-Path $folderPath)) {
    New-Item -Path $folderPath -ItemType Directory -Force | Out-Null
    Write-Host "`n[+] Folder created successfully at $folderPath`n"
} else {
    Write-Host "`n[+] Folder already exists at $folderPath`n"
}

Write-Host "[+] Set new file to Service folder`n"
$urlBinary = "https://raw.githubusercontent.com/nickvourd/Windows-Local-Privilege-Escalation-Cookbook/master/Lab-Setup-Binary/Service%201.exe"
Invoke-WebRequest -Uri $urlBinary -OutFile "$folderPath\Service 1.exe"

Write-Host "[+] Granting write privileges to BUILTIN\Users for the folder`n"
icacls "C:\Program Files\Vulnerable Service1" /grant BUILTIN\Users:W

Write-Host "[+] Installing the Service 1`n"
New-Service -Name "Vulnerable Service 1" `
    -BinaryPathName "C:\Program Files\Vulnerable Service1\Service 1.exe" `
    -DisplayName "Vuln Service 1" `
    -Description "My Custom Vulnerable Service 1" `
    -StartupType Automatic

Write-Host "[+] Editing the permissions of the Service 1`n"
cmd.exe /c 'sc sdset "Vulnerable Service 1" D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;CCLCSWLOCRRC;;;AU)(A;;CCLCSWRPWPDTLOCRRC;;;PU)(A;;RPWP;;;BU)'

Write-Host "[+] Done. Start the service or reboot to trigger the unquoted path."