#Requires -RunAsAdministrator
# Installe VMware Tools depuis l'ISO monté : sans eux, Packer n'obtient pas l'adresse IP de la VM.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$volume = Get-Volume | Where-Object { $_.DriveLetter -and $_.FileSystemLabel -like 'VMware Tools*' } | Select-Object -First 1
if (-not $volume) { throw 'ISO VMware Tools introuvable.' }

$setup = 'setup64.exe', 'setup.exe' |
    ForEach-Object { "$($volume.DriveLetter):\$_" } |
    Where-Object { Test-Path $_ } |
    Select-Object -First 1
if (-not $setup) { throw 'Programme d''installation VMware Tools introuvable.' }

$process = Start-Process -FilePath $setup -ArgumentList '/S /v "/qn REBOOT=R"' -Wait -PassThru
if ($process.ExitCode -notin 0, 3010) { throw "Installation VMware Tools en échec : $($process.ExitCode)" }
