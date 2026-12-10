resource "azurerm_storage_container_immutability_policy" "time_based" {
  for_each = var.time_based_containers

  storage_container_resource_manager_id = each.value.container_id
  immutability_period_in_days           = each.value.retention_days
  locked                                = var.lock_policies
  protected_append_writes_enabled       = false
}

resource "terraform_data" "legal_hold" {
  for_each = var.legal_hold_containers

  input = {
    resource_group_name  = var.resource_group_name
    storage_account_name = var.storage_account_name
    container_name       = each.key
    tags                 = join(" ", each.value)
  }

  triggers_replace = {
    resource_group_name  = var.resource_group_name
    storage_account_name = var.storage_account_name
    container_name       = each.key
    tags                 = join(" ", each.value)
  }

  provisioner "local-exec" {
    interpreter = ["PowerShell", "-Command"]
    command     = "az storage container legal-hold set --resource-group '${self.input.resource_group_name}' --account-name '${self.input.storage_account_name}' --container-name '${self.input.container_name}' --tags ${self.input.tags} --output none"
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["PowerShell", "-Command"]
    command     = "az storage container legal-hold clear --resource-group '${self.input.resource_group_name}' --account-name '${self.input.storage_account_name}' --container-name '${self.input.container_name}' --tags ${self.input.tags} --output none"
  }
}
