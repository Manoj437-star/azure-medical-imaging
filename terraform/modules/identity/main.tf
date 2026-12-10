resource "azurerm_user_assigned_identity" "func" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

# Read DICOM blobs and write non-PHI lifecycle metadata (x-ms-meta-*) on imaging storage.
# WORM and Legal Hold controls still block overwrite/deletion even with Contributor.
resource "azurerm_role_assignment" "imaging_blob_contributor" {
  scope                = var.imaging_storage_account_id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.func.principal_id
}

# Function host runtime permissions on the dedicated Function Host Storage Account.
resource "azurerm_role_assignment" "funchost_blob_owner" {
  scope                = var.func_host_storage_account_id
  role_definition_name = "Storage Blob Data Owner"
  principal_id         = azurerm_user_assigned_identity.func.principal_id
}

resource "azurerm_role_assignment" "funchost_queue_contributor" {
  scope                = var.func_host_storage_account_id
  role_definition_name = "Storage Queue Data Contributor"
  principal_id         = azurerm_user_assigned_identity.func.principal_id
}

resource "azurerm_role_assignment" "funchost_table_contributor" {
  scope                = var.func_host_storage_account_id
  role_definition_name = "Storage Table Data Contributor"
  principal_id         = azurerm_user_assigned_identity.func.principal_id
}
