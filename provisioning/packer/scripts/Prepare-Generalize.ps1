#Requires -RunAsAdministrator
# Dépose les fichiers du premier démarrage avant sysprep. Source : le CD de réponses (label cidata).
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$allowed = $env:DAC_ALLOWED_REMOTE
if ($allowed -notmatch '^[0-9.]+(/[0-9]+)?$') { throw "DAC_ALLOWED_REMOTE invalide : '$allowed'" }

$volume = Get-Volume | Where-Object { $_.DriveLetter -and $_.FileSystemLabel -eq 'cidata' } | Select-Object -First 1
if (-not $volume) { throw 'CD de réponses introuvable.' }

# Dossier réservé aux administrateurs : ces scripts s'exécutent en SYSTEM.
$target = "$env:windir\Setup\Scripts"
New-Item -ItemType Directory -Path $target -Force | Out-Null
foreach ($file in 'Configure-WinRMHttps.ps1', 'Invoke-FirstBoot.ps1', 'unattend-clone.xml') {
    Copy-Item -Path "$($volume.DriveLetter):\$file" -Destination $target -Force
}
Set-Content -Path "$target\SetupComplete.cmd" -Encoding Ascii -Value @(
    '@echo off'
    "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"%~dp0Invoke-FirstBoot.ps1`" -AllowedRemoteAddress $allowed > `"%~dp0FirstBoot.log`" 2>&1"
)
