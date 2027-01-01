# Copier en ws2025.pkrvars.hcl (ignoré par Git) et adapter. Mots de passe : variables d'environnement PKR_VAR_*.
vcenter_server       = "vcenter.lab.local"
vcenter_username     = "svc-packer@vsphere.local"
datacenter           = "DC-LAB"
cluster              = "CL-LAB"
datastore            = "DS-LAB"
network              = "VLAN10-T0"
iso_path             = "[DS-LAB] iso/ws2025.iso"
winrm_allowed_remote = "10.10.10.60"
