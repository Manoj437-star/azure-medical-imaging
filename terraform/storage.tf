module "storage" {
  source = "./modules/storage"

  storage_account_prefix     = local.naming.storage_imaging
  resource_group_name        = module.resource_group.name
  location                   = module.resource_group.location
  enable_ra_grs              = var.enable_ra_grs
  container_names            = distinct(concat(var.initial_containers, var.additional_containers, var.worm_containers))
  shared_access_key_enabled  = var.shared_access_key_enabled
  network_default_action     = var.network_default_action
  allowed_ip_ranges          = var.allowed_ip_ranges
  virtual_network_subnet_ids = [azurerm_subnet.func_integration.id]
  blob_soft_delete_days      = var.blob_soft_delete_days
  container_soft_delete_days = var.container_soft_delete_days
  worm_retention_days        = var.worm_retention_days
  lifecycle_cool_days        = var.lifecycle_cool_days
  lifecycle_cold_days        = var.lifecycle_cold_days
  lifecycle_delete_days      = var.lifecycle_delete_days
  tags                       = local.common_tags
}
