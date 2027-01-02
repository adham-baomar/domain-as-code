#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Expose WinRM uniquement en HTTPS (5986) avec un certificat auto-signé temporaire et épinglable.
.DESCRIPTION
    Rejouable : réutilise le certificat tant qu'il couvre les noms et IP courants.
    A relancer après clonage d'un modèle avec -Renew, pour ne pas partager la même clé privée.
    Basic et CredSSP sont désactivés. Negotiate reste actif : hors domaine, Kerberos est impossible.
#>
[CmdletBinding()]
param(
    [string[]]$AllowedRemoteAddress = @('10.10.10.0/24'),
    [ValidateRange(1, 90)][int]$ValidityDays = 30,
    [string]$ExportDirectory = "$env:ProgramData\dac",
    [ValidateSet('Relaxed', 'Strict')][string]$CbtHardeningLevel = 'Relaxed',
    [switch]$Renew,
    [switch]$CleanupUnattend
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$friendlyName = 'DAC-WinRM-Bootstrap'
$httpsPort = 5986

Set-Service -Name WinRM -StartupType Automatic
Start-Service -Name WinRM

# --- Certificat ---
$names = @($env:COMPUTERNAME, [System.Net.Dns]::GetHostEntry('').HostName) | Select-Object -Unique
$addresses = @(Get-NetIPAddress -AddressFamily IPv4 |
        Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' } |
        Select-Object -ExpandProperty IPAddress | Sort-Object)
$san = (@($names | ForEach-Object { "DNS=$_" }) + @($addresses | ForEach-Object { "IPAddress=$_" })) -join '&'
# Le SAN est consigné dans le nom convivial pour détecter un changement de nom ou d'IP.
$certLabel = "$friendlyName $san"

$existing = @(Get-ChildItem -Path Cert:\LocalMachine\My | Where-Object { $_.FriendlyName -like "$friendlyName*" })
$cert = $existing |
    Where-Object { -not $Renew -and $_.FriendlyName -eq $certLabel -and $_.NotAfter -gt (Get-Date).AddDays(2) } |
    Select-Object -First 1

if (-not $cert) {
    $certParams = @{
        Type              = 'Custom'
        Subject           = "CN=$env:COMPUTERNAME"
        FriendlyName      = $certLabel
        CertStoreLocation = 'Cert:\LocalMachine\My'
        KeyAlgorithm      = 'RSA'
        KeyLength         = 3072
        HashAlgorithm     = 'SHA256'
        KeyExportPolicy   = 'NonExportable'
        KeyUsage          = 'DigitalSignature', 'KeyEncipherment'
        NotAfter          = (Get-Date).AddDays($ValidityDays)
        TextExtension     = @("2.5.29.17={text}$san", '2.5.29.37={text}1.3.6.1.5.5.7.3.1')
    }
    $cert = New-SelfSignedCertificate @certParams
}

# --- Authentification (avant d'ouvrir le port) ---
$settings = [ordered]@{
    'Service\Auth\Basic'                       = $false
    'Service\Auth\CredSSP'                     = $false
    'Service\Auth\Certificate'                 = $false
    'Service\Auth\Kerberos'                    = $true
    'Service\Auth\Negotiate'                   = $true
    'Service\Auth\CbtHardeningLevel'           = $CbtHardeningLevel
    'Service\AllowUnencrypted'                 = $false
    'Service\EnableCompatibilityHttpListener'  = $false
    'Service\EnableCompatibilityHttpsListener' = $false
    'Client\Auth\Basic'                        = $false
    'Client\Auth\CredSSP'                      = $false
    'Client\AllowUnencrypted'                  = $false
}
foreach ($key in $settings.Keys) {
    Set-Item -Path "WSMan:\localhost\$key" -Value $settings[$key] -Force
}

# --- Listener : HTTPS seul ---
Get-ChildItem -Path WSMan:\localhost\Listener | Remove-Item -Recurse -Force
New-Item -Path WSMan:\localhost\Listener -Transport HTTPS -Address * `
    -CertificateThumbPrint $cert.Thumbprint -Force | Out-Null

# -Path obligatoire : -DeleteKey n'existe que sur le lecteur Cert:, et est refusé sur un pipeline vide.
foreach ($old in $existing | Where-Object { $_.Thumbprint -ne $cert.Thumbprint }) {
    $path = "Cert:\LocalMachine\My\$($old.Thumbprint)"
    try {
        Remove-Item -Path $path -DeleteKey -Force
    } catch {
        # Après sysprep, la clé de l'ancien certificat n'existe plus (« Keyset does not exist »).
        if (Test-Path -Path $path) { Remove-Item -Path $path -Force }
    }
}

# --- Pare-feu ---
Set-NetFirewallProfile -Profile Domain, Private, Public -Enabled True
Get-NetFirewallRule -Name 'WINRM-HTTP-In-TCP*' -ErrorAction SilentlyContinue | Disable-NetFirewallRule
Get-NetFirewallRule -Name 'DAC-WinRM-*' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -Name 'DAC-WinRM-HTTP-Block' -DisplayName 'DAC - Bloquer WinRM HTTP' `
    -Direction Inbound -Protocol TCP -LocalPort 5985 -Action Block -Profile Any | Out-Null
New-NetFirewallRule -Name 'DAC-WinRM-HTTPS-In' -DisplayName 'DAC - WinRM HTTPS' `
    -Direction Inbound -Protocol TCP -LocalPort $httpsPort -Action Allow -Profile Any `
    -RemoteAddress $AllowedRemoteAddress | Out-Null
# La règle Windows par défaut autoriserait aussi 5986 depuis n'importe quelle source.
Get-NetFirewallRule -Name 'WINRM-HTTPS-In-TCP*' -ErrorAction SilentlyContinue | Disable-NetFirewallRule

# --- Export du certificat public (à épingler côté contrôleur) ---
New-Item -ItemType Directory -Path $ExportDirectory -Force | Out-Null
$base64 = [Convert]::ToBase64String($cert.RawData, [Base64FormattingOptions]::InsertLineBreaks)
$pemPath = Join-Path $ExportDirectory 'winrm.pem'
Set-Content -Path $pemPath -Encoding Ascii -Value "-----BEGIN CERTIFICATE-----`r`n$base64`r`n-----END CERTIFICATE-----"
$sha = [System.Security.Cryptography.SHA256]::Create()
$fingerprint = ([BitConverter]::ToString($sha.ComputeHash($cert.RawData))) -replace '-', ':'

# --- Traces du mot de passe d'installation ---
if ($CleanupUnattend) {
    $winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    Set-ItemProperty -Path $winlogon -Name AutoAdminLogon -Value '0'
    Remove-ItemProperty -Path $winlogon -Name DefaultPassword -ErrorAction SilentlyContinue
    Remove-Item -Path "$env:windir\Panther\unattend.xml", "$env:windir\Panther\Unattend\unattend.xml" `
        -Force -ErrorAction SilentlyContinue
}

[pscustomobject]@{
    ComputerName = $env:COMPUTERNAME
    Port         = $httpsPort
    Thumbprint   = $cert.Thumbprint
    Sha256       = $fingerprint
    NotAfter     = $cert.NotAfter
    Certificate  = $pemPath
} | Format-List
