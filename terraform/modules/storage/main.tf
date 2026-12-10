resource "random_string" "storage_suffix" {
  length  = 6
  upper   = false
  special = false
}

locals {
  # Azure Storage Account names must be 3-24 lowercase alphanumeric characters.
  imaging_account_name = substr("${var.storage_account_prefix}${random_string.storage_suffix.result}", 0, 24)
  effective_network_action = (
    length(var.allowed_ip_ranges) > 0 ? "Deny" : var.network_default_action
  )
}

resource "azurerm_storage_account" "imaging" {
  name                     = local.imaging_account_name
  resource_group_name      = var.resource_group_name
  location                 = var.location
  account_kind             = "StorageV2"
  account_tier             = "Standard"
  account_replication_type = var.enable_ra_grs ? "RAGRS" : "LRS"
  access_tier              = "Hot"

  # Enable ADLS Gen2 Hierarchical Namespace
  is_hns_enabled = true

  # Security defaults
  https_traffic_only_enabled      = true
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  public_network_access_enabled   = true
  default_to_oauth_authentication = true
  shared_access_key_enabled       = var.shared_access_key_enabled

  identity {
    type = "SystemAssigned"
  }

  blob_properties {
    delete_retention_policy {
      days = var.blob_soft_delete_days
    }
    container_delete_retention_policy {
      days = var.container_soft_delete_days
    }
  }

  network_rules {
    default_action             = local.effective_network_action
    bypass                     = ["AzureServices", "Logging", "Metrics"]
    ip_rules                   = var.allowed_ip_ranges
    virtual_network_subnet_ids = var.virtual_network_subnet_ids
  }

  tags = var.tags
}

resource "azurerm_storage_container" "containers" {
  for_each = toset(var.container_names)

  name                  = each.value
  storage_account_id    = azurerm_storage_account.imaging.id
  container_access_type = "private"
}
