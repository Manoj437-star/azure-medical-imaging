locals {
  lifecycle_production_prefixes      = ["raw-imaging/", "hot-archive/", "cold-archive/"]
  lifecycle_compliance_hold_prefixes = ["compliance-hold/"]

  lifecycle_policy_json = jsonencode({
    rules = [
      {
        enabled = true
        name    = "medical-imaging-production-lifecycle"
        type    = "Lifecycle"
        definition = {
          filters = {
            blobTypes   = ["blockBlob"]
            prefixMatch = local.lifecycle_production_prefixes
          }
          actions = {
            baseBlob = {
              tierToCool = {
                daysAfterModificationGreaterThan = var.lifecycle_cool_days
              }
              tierToCold = {
                daysAfterModificationGreaterThan = var.lifecycle_cold_days
              }
              delete = {
                daysAfterModificationGreaterThan = var.lifecycle_delete_days
              }
            }
          }
        }
      },
      {
        enabled = true
        name    = "compliance-hold-tiering-no-delete"
        type    = "Lifecycle"
        definition = {
          filters = {
            blobTypes   = ["blockBlob"]
            prefixMatch = local.lifecycle_compliance_hold_prefixes
          }
          actions = {
            baseBlob = {
              tierToCool = {
                daysAfterModificationGreaterThan = var.lifecycle_cool_days
              }
              tierToCold = {
                daysAfterModificationGreaterThan = var.lifecycle_cold_days
              }
            }
          }
        }
      }
    ]
  })
}

resource "azurerm_storage_management_policy" "imaging" {
  storage_account_id = module.storage.storage_account_id

  # Production imaging containers: Hot (0-6m) -> Cool (180d) -> Cold (540d) -> Delete (2555d).
  # No Archive tier transition (business requires <= 1 hour online retrieval).
  # Deletion remains subject to active WORM time-based retention and Legal Hold policies.
  rule {
    name    = "medical-imaging-production-lifecycle"
    enabled = true

    filters {
      prefix_match = local.lifecycle_production_prefixes
      blob_types   = ["blockBlob"]
    }

    actions {
      base_blob {
        tier_to_cool_after_days_since_modification_greater_than = var.lifecycle_cool_days
        tier_to_cold_after_days_since_modification_greater_than = var.lifecycle_cold_days
        delete_after_days_since_modification_greater_than       = var.lifecycle_delete_days
      }
    }
  }

  # Compliance-hold container: cost-tier to Cool/Cold over time, NEVER auto-delete.
  # Containers archive-demo and rehydration-test are intentionally excluded from all rules.
  rule {
    name    = "compliance-hold-tiering-no-delete"
    enabled = true

    filters {
      prefix_match = local.lifecycle_compliance_hold_prefixes
      blob_types   = ["blockBlob"]
    }

    actions {
      base_blob {
        tier_to_cool_after_days_since_modification_greater_than = var.lifecycle_cool_days
        tier_to_cold_after_days_since_modification_greater_than = var.lifecycle_cold_days
      }
    }
  }
}
