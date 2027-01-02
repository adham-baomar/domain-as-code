#Requires -RunAsAdministrator
# Premier démarrage d'un clone (SetupComplete.cmd) : nouveau certificat WinRM, celui du build est supprimé.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$AllowedRemoteAddress)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Attendre une adresse (60 s au plus) pour qu'elle figure dans le certificat.
foreach ($try in 1..30) {
    if (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' }) { break }
    Start-Sleep -Seconds 2
}

& "$PSScriptRoot\Configure-WinRMHttps.ps1" -AllowedRemoteAddress $AllowedRemoteAddress -Renew
