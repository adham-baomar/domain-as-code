output "domain_controllers" {
  value = { for name, vm in vsphere_virtual_machine.dc : name => var.domain_controllers[name].ip }
}
