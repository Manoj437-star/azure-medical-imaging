output "storage_account_id" {
  description = "Resource ID of the ADLS Gen2 medical imaging Storage Account."
  value       = azurerm_storage_account.imaging.id
}

output "storage_account_name" {
  description = "Globally unique name of the medical imaging Storage Account."
  value       = azurerm_storage_account.imaging.name
}

output "account_replication_type" {
  description = "Configured replication type (RAGRS or LRS)."
  value       = azurerm_storage_account.imaging.account_replication_type
}

output "is_hns_enabled" {
  description = "Whether ADLS Gen2 Hierarchical Namespace is enabled."
  value       = azurerm_storage_account.imaging.is_hns_enabled
}

output "primary_blob_endpoint" {
  description = "Primary region Blob service endpoint."
  value       = azurerm_storage_account.imaging.primary_blob_endpoint
}

output "secondary_blob_endpoint" {
  description = "Secondary region read-only Blob service endpoint (RA-GRS)."
  value       = azurerm_storage_account.imaging.secondary_blob_endpoint
}

output "primary_dfs_endpoint" {
  description = "Primary region ADLS Gen2 DFS endpoint."
  value       = azurerm_storage_account.imaging.primary_dfs_endpoint
}

output "secondary_dfs_endpoint" {
  description = "Secondary region read-only ADLS Gen2 DFS endpoint (RA-GRS)."
  value       = azurerm_storage_account.imaging.secondary_dfs_endpoint
}

output "identity_principal_id" {
  description = "System-Assigned Managed Identity Principal ID of the Storage Account."
  value       = azurerm_storage_account.imaging.identity[0].principal_id
}

output "container_names" {
  description = "Provisioned private container names."
  value       = sort(keys(azurerm_storage_container.containers))
}

output "container_ids" {
  description = "Map of container name to ARM resource ID."
  value       = { for k, v in azurerm_storage_container.containers : k => v.id }
}

output "status" {
  description = "Module implementation status."
  value       = "implemented-phase-3"
}
