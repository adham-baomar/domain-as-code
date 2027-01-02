# Copier en ws2025.pkrvars.hcl (ignoré par Git) et adapter les <...>. Mots de passe : variables d'environnement PKR_VAR_*.
vcenter_server       = "<FQDN_VCENTER>" # nom présent dans le certificat, résolu via /etc/hosts
vcenter_username     = "svc-packer@vsphere.local"
datacenter           = "<DATACENTER>"
cluster              = "<CLUSTER>"
host                 = "<FQDN_ESXI>" # "" si le cluster a DRS et que DS_DAC_LAB est partagé
datastore            = "DS_DAC_LAB"
folder               = "Lab-Domain-as-Code"
network              = "DAC-T0"
vm_version           = 19
guest_os_type        = "windows2019srvNext_64Guest"
iso_path             = "[DS_DAC_LAB] <DOSSIER>/<ISO_WS2025>.iso"
winrm_allowed_remote = "10.10.10.60"
build_subnet         = "10.10.10.0/24"
product_key          = "" # ISO d'évaluation
