resource "random_string" "cosmos_suffix" {
  length  = 6
  upper   = false
  special = false
}

resource "azurerm_cosmosdb_account" "imaging" {
  name                                  = substr("${local.naming.cosmos_account}-${random_string.cosmos_suffix.result}", 0, 44)
  location                              = module.resource_group.location
  resource_group_name                   = module.resource_group.name
  offer_type                            = "Standard"
  kind                                  = "GlobalDocumentDB"
  local_authentication_enabled          = false
  public_network_access_enabled         = true
  is_virtual_network_filter_enabled     = true
  network_acl_bypass_for_azure_services = true
  ip_range_filter                       = toset(var.allowed_ip_ranges)

  capabilities {
    name = "EnableServerless"
  }

  consistency_policy {
    consistency_level = "Session"
  }

  geo_location {
    location          = module.resource_group.location
    failover_priority = 0
  }

  virtual_network_rule {
    id = azurerm_subnet.func_integration.id
  }

  tags = local.common_tags
}

resource "azurerm_cosmosdb_sql_database" "medical_imaging" {
  name                = "MedicalImagingDB"
  resource_group_name = module.resource_group.name
  account_name        = azurerm_cosmosdb_account.imaging.name
}

resource "azurerm_cosmosdb_sql_container" "dicom_metadata" {
  name                  = "DicomMetadata"
  resource_group_name   = module.resource_group.name
  account_name          = azurerm_cosmosdb_account.imaging.name
  database_name         = azurerm_cosmosdb_sql_database.medical_imaging.name
  partition_key_paths   = ["/StudyInstanceUID"]
  partition_key_version = 2
}

# Cosmos DB Built-in Data Contributor (00000000-0000-0000-0000-000000000002)
resource "azurerm_cosmosdb_sql_role_assignment" "func_contributor" {
  resource_group_name = module.resource_group.name
  account_name        = azurerm_cosmosdb_account.imaging.name
  role_definition_id  = "${azurerm_cosmosdb_account.imaging.id}/sqlRoleDefinitions/00000000-0000-0000-0000-000000000002"
  principal_id        = module.identity.principal_id
  scope               = azurerm_cosmosdb_account.imaging.id
}
