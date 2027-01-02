# Image Windows Server 2025 sur vSphere. Aucun secret dans ce fichier : PKR_VAR_vcenter_password, PKR_VAR_admin_password.
packer {
  required_version = ">= 1.16.0"
  required_plugins {
    vsphere = {
      source  = "github.com/vmware/vsphere"
      version = "= 2.5.1"
    }
  }
}

# --- vCenter ---
variable "vcenter_server" { type = string }
variable "vcenter_username" { type = string }
variable "vcenter_password" {
  type      = string
  sensitive = true
}
variable "datacenter" { type = string }
variable "cluster" { type = string }
variable "datastore" { type = string }
variable "host" {
  type        = string
  description = "ESXi cible. Obligatoire si le cluster n'a pas DRS ou si le datastore est local."
  default     = ""
}
variable "folder" {
  type    = string
  default = ""
}
variable "network" {
  type        = string
  description = "Groupe de ports du réseau de build (DHCP requis)."
}

# --- VM ---
variable "vm_name" {
  type    = string
  default = "tpl-ws2025"
}
variable "guest_os_type" {
  type = string
  # vSphere 7 : pas d'identifiant WS2025 ; sur vSphere 8, "windows2022srvNext_64Guest".
  default = "windows2019srvNext_64Guest"
}
variable "vm_version" {
  type        = number
  description = "Version matérielle : 19 = ESXi 7.0 U2 et suivants."
  default     = 19
}
variable "iso_path" {
  type        = string
  description = "Ex. \"[datastore] iso/ws2025.iso\"."
}
variable "tools_iso_path" {
  type    = string
  default = "[] /vmimages/tools-isoimages/windows.iso"
}
variable "convert_to_template" {
  type    = bool
  default = true
}

# --- Système ---
variable "image_name" {
  type    = string
  default = "Windows Server 2025 SERVERSTANDARDCORE"
}
variable "product_key" {
  type    = string
  default = ""
}
variable "admin_password" {
  type      = string
  sensitive = true
  validation {
    condition     = length(var.admin_password) >= 14
    error_message = "Le mot de passe temporaire doit compter au moins 14 caractères."
  }
}
variable "winrm_allowed_remote" {
  type        = string
  description = "Une seule IP ou un seul CIDR : celui de la machine qui exécute Packer."
  default     = "10.10.10.60"
  validation {
    condition     = can(regex("^[0-9.]+(/[0-9]+)?$", var.winrm_allowed_remote))
    error_message = "Une seule adresse IPv4 ou un seul CIDR."
  }
}
variable "build_subnet" {
  type    = string
  default = "10.10.10.0/24"
}

locals {
  # Le mot de passe est inséré dans du XML : échappement obligatoire.
  admin_password_xml = replace(replace(replace(var.admin_password, "&", "&amp;"), "<", "&lt;"), ">", "&gt;")
}

source "vsphere-iso" "ws2025" {
  vcenter_server      = var.vcenter_server
  username            = var.vcenter_username
  password            = var.vcenter_password
  insecure_connection = false

  datacenter = var.datacenter
  cluster    = var.cluster
  host       = var.host
  datastore  = var.datastore
  folder     = var.folder

  vm_name              = var.vm_name
  guest_os_type        = var.guest_os_type
  vm_version           = var.vm_version
  firmware             = "efi-secure"
  CPUs                 = 2
  RAM                  = 4096
  disk_controller_type = ["pvscsi"]
  storage {
    disk_size             = 61440
    disk_thin_provisioned = true
  }
  network_adapters {
    network      = var.network
    network_card = "e1000e"
  }

  iso_paths = [var.iso_path, var.tools_iso_path]
  cd_label  = "cidata"
  cd_files = [
    "${path.root}/scripts/Configure-WinRMHttps.ps1",
    "${path.root}/scripts/Install-VMwareTools.ps1",
    "${path.root}/scripts/Invoke-FirstBoot.ps1",
    "${path.root}/scripts/unattend-clone.xml",
  ]
  cd_content = {
    "autounattend.xml" = templatefile("${path.root}/unattend.xml", {
      admin_password       = local.admin_password_xml
      image_name           = var.image_name
      product_key          = var.product_key
      winrm_allowed_remote = var.winrm_allowed_remote
    })
  }

  boot_order   = "disk,cdrom"
  boot_wait    = "3s"
  boot_command = ["<spacebar><wait><spacebar><wait><spacebar>"]

  ip_wait_address = var.build_subnet
  communicator    = "winrm"
  winrm_username  = "Administrator"
  winrm_password  = var.admin_password
  winrm_port      = 5986
  winrm_use_ssl   = true
  winrm_use_ntlm  = true
  winrm_timeout   = "45m"
  # EXC-03 (DAT) : certificat auto-signé créé pendant l'installation, impossible à épingler à l'avance.
  winrm_insecure = true

  # L'arrêt généralise l'image (nouveau SID au clonage).
  shutdown_command = "C:\\Windows\\System32\\Sysprep\\sysprep.exe /generalize /oobe /mode:vm /shutdown /quiet /unattend:C:\\Windows\\Setup\\Scripts\\unattend-clone.xml"
  shutdown_timeout = "30m"
  remove_cdrom     = true
  # Le CD de réponses contient le mot de passe temporaire : le supprimer du datastore.
  remote_cache_cleanup = true
  convert_to_template  = var.convert_to_template
}

build {
  sources = ["source.vsphere-iso.ws2025"]

  # Contrôle J1 : le build échoue si WinRM n'est pas conforme.
  provisioner "powershell" {
    inline = [
      "$ErrorActionPreference = 'Stop'",
      "$t = @(Get-ChildItem WSMan:\\localhost\\Listener | ForEach-Object { $_.Keys -join ',' })",
      "if ($t.Count -ne 1 -or $t[0] -notmatch 'Transport=HTTPS') { throw \"Listeners inattendus : $t\" }",
      "foreach ($a in 'Basic', 'CredSSP') { if ((Get-Item WSMan:\\localhost\\Service\\Auth\\$a).Value -ne 'false') { throw \"$a actif\" } }",
      "Get-NetFirewallRule -Name 'DAC-WinRM-HTTP-Block', 'DAC-WinRM-HTTPS-In' | Format-Table Name, Enabled, Action",
      "Get-Content \"$env:ProgramData\\dac\\winrm.pem\"",
    ]
  }

  provisioner "powershell" {
    script           = "${path.root}/scripts/Prepare-Generalize.ps1"
    environment_vars = ["DAC_ALLOWED_REMOTE=${var.winrm_allowed_remote}"]
  }
}
