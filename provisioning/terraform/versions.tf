terraform {
  required_version = ">= 1.9.0"
  required_providers {
    vsphere = {
      source  = "vmware/vsphere"
      version = "= 2.17.1"
    }
  }
}

# Mot de passe : TF_VAR_vcenter_password. Le certificat du vCenter doit être approuvé (J1 §4.2).
provider "vsphere" {
  vsphere_server       = var.vcenter_server
  user                 = var.vcenter_username
  password             = var.vcenter_password
  allow_unverified_ssl = false
}
