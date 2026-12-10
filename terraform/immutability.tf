module "immutability" {
  source = "./modules/immutability"

  resource_group_name  = module.resource_group.name
  storage_account_name = module.storage.storage_account_name
  lock_policies        = var.worm_lock_policies

  # Isolated POC test container (worm-poc) + compliance-hold get unlocked 2555-day WORM retention.
  # Production ingestion/tiering containers (raw-imaging, hot-archive, cold-archive) are not locked automatically.
  time_based_containers = {
    "worm-poc" = {
      container_id   = module.storage.container_ids["worm-poc"]
      retention_days = var.worm_retention_days
    }
    "compliance-hold" = {
      container_id   = module.storage.container_ids["compliance-hold"]
      retention_days = var.worm_retention_days
    }
  }

  # Actual Azure container-level Legal Hold (not blob metadata tags).
  legal_hold_containers = {
    "compliance-hold" = var.legal_hold_tags
  }

  depends_on = [module.storage]
}
