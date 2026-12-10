module "identity" {
  source = "./modules/identity"

  name                         = local.naming.managed_identity
  resource_group_name          = module.resource_group.name
  location                     = module.resource_group.location
  imaging_storage_account_id   = module.storage.storage_account_id
  func_host_storage_account_id = azurerm_storage_account.func_host.id
  tags                         = local.common_tags
}
