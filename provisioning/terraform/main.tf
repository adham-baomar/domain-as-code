data "vsphere_datacenter" "dc" {
  name = var.datacenter
}

data "vsphere_compute_cluster" "cluster" {
  name          = var.cluster
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_host" "host" {
  count         = var.esxi_host == "" ? 0 : 1
  name          = var.esxi_host
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_datastore" "ds" {
  name          = var.datastore
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_network" "net" {
  name          = var.network
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_virtual_machine" "template" {
  name          = var.template_name
  datacenter_id = data.vsphere_datacenter.dc.id
}

resource "vsphere_virtual_machine" "dc" {
  for_each = var.domain_controllers

  name             = each.key
  folder           = var.folder
  resource_pool_id = data.vsphere_compute_cluster.cluster.resource_pool_id
  host_system_id   = var.esxi_host == "" ? null : data.vsphere_host.host[0].id
  datastore_id     = data.vsphere_datastore.ds.id

  num_cpus                = each.value.cpus
  memory                  = each.value.ram
  guest_id                = data.vsphere_virtual_machine.template.guest_id
  firmware                = data.vsphere_virtual_machine.template.firmware
  efi_secure_boot_enabled = true
  scsi_type               = data.vsphere_virtual_machine.template.scsi_type

  network_interface {
    network_id   = data.vsphere_network.net.id
    adapter_type = data.vsphere_virtual_machine.template.network_interface_types[0]
  }

  disk {
    label            = "disk0"
    size             = data.vsphere_virtual_machine.template.disks[0].size
    thin_provisioned = true
  }

  clone {
    template_uuid = data.vsphere_virtual_machine.template.id

    dynamic "customize" {
      for_each = var.customize ? [1] : []
      content {
        timeout = 30

        windows_options {
          computer_name    = each.key
          workgroup        = "WORKGROUP"
          admin_password   = var.admin_password
          auto_logon       = true
          auto_logon_count = 1
          # Nom et IP changent : le certificat WinRM du premier démarrage doit être refait.
          run_once_command_list = [
            "cmd.exe /c tzutil /s UTC",
            "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\Windows\\Setup\\Scripts\\Configure-WinRMHttps.ps1 -AllowedRemoteAddress ${var.winrm_allowed_remote} -CleanupUnattend",
          ]
        }

        network_interface {
          ipv4_address    = each.value.ip
          ipv4_netmask    = 24
          dns_server_list = each.value.dns
        }
        ipv4_gateway = var.gateway
      }
    }
  }

  # Un DC ne se remplace pas par Terraform : reconstruire le template ne doit rien détruire.
  lifecycle {
    prevent_destroy = true
    ignore_changes  = [clone]
  }
}
