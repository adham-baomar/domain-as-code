# Copier en lab.tfvars (ignoré par Git). Mots de passe : TF_VAR_vcenter_password, TF_VAR_admin_password.
vcenter_server   = "<FQDN_VCENTER>"
vcenter_username = "svc-packer@vsphere.local"
datacenter       = "<DATACENTER>"
cluster          = "<CLUSTER>"
esxi_host        = "<FQDN_ESXI>" # "" si DRS
datastore        = "DS_DAC_LAB"
