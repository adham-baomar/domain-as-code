variable "vcenter_server" { type = string }
variable "vcenter_username" { type = string }
variable "vcenter_password" {
  type      = string
  sensitive = true
}
variable "datacenter" { type = string }
variable "cluster" { type = string }
variable "esxi_host" {
  type        = string
  default     = ""
  description = "ESXi cible. Obligatoire sans DRS."
}
variable "datastore" {
  type    = string
  default = "DS_DAC_LAB"
}
variable "network" {
  type    = string
  default = "DAC-T0"
}
variable "folder" {
  type    = string
  default = "Lab-Domain-as-Code"
}
variable "template_name" {
  type    = string
  default = "tpl-ws2025"
}
variable "admin_password" {
  type        = string
  sensitive   = true
  description = "Administrator local des clones (TF_VAR_admin_password = DAC_BOOTSTRAP_PASSWORD). Présent dans l'état Terraform."
  validation {
    condition     = length(var.admin_password) >= 20
    error_message = "Au moins 20 caractères (futur Administrator du domaine)."
  }
}
variable "customize" {
  type        = bool
  default     = true
  description = "Personnalisation vSphere (nom, IP, mot de passe). false : réglage manuel à la console (docs/J2-AD.md)."
}
variable "gateway" {
  type    = string
  default = "10.10.10.1"
}
variable "winrm_allowed_remote" {
  type    = string
  default = "10.10.10.60"
}
variable "domain_controllers" {
  type = map(object({
    ip   = string
    dns  = list(string)
    cpus = optional(number, 2)
    ram  = optional(number, 4096)
  }))
  default = {
    DC01 = { ip = "10.10.10.11", dns = ["127.0.0.1"] }
    DC02 = { ip = "10.10.10.12", dns = ["10.10.10.11"] }
  }
}
