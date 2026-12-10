output "naming_conventions" {
  description = "Standardized Azure resource naming map for this POC."
  value       = local.naming
}

output "primary_region" {
  description = "Primary Azure region (Region A)."
  value       = var.primary_region
}

output "secondary_region" {
  description = "Paired secondary Azure region (Region B)."
  value       = var.secondary_region
}

output "common_tags" {
  description = "Standardized governance and compliance tags applied across resources."
  value       = local.common_tags
}

output "resource_group_id" {
  description = "Resource ID of the deployed Resource Group."
  value       = module.resource_group.id
}

output "resource_group_name" {
  description = "Name of the deployed Resource Group."
  value       = module.resource_group.name
}

output "resource_group_location" {
  description = "Location of the deployed Resource Group."
  value       = module.resource_group.location
}

output "storage_account_id" {
  description = "Resource ID of the ADLS Gen2 medical imaging Storage Account."
  value       = module.storage.storage_account_id
}

output "storage_account_name" {
  description = "Name of the ADLS Gen2 medical imaging Storage Account."
  value       = module.storage.storage_account_name
}

output "storage_replication_type" {
  description = "Configured replication type on the medical imaging Storage Account."
  value       = module.storage.account_replication_type
}

output "storage_is_hns_enabled" {
  description = "Confirms ADLS Gen2 Hierarchical Namespace is enabled."
  value       = module.storage.is_hns_enabled
}

output "primary_blob_endpoint" {
  description = "Primary Blob endpoint."
  value       = module.storage.primary_blob_endpoint
}

output "secondary_blob_endpoint" {
  description = "Secondary read-only Blob endpoint (RA-GRS)."
  value       = module.storage.secondary_blob_endpoint
}

output "primary_dfs_endpoint" {
  description = "Primary ADLS Gen2 DFS endpoint."
  value       = module.storage.primary_dfs_endpoint
}

output "secondary_dfs_endpoint" {
  description = "Secondary read-only ADLS Gen2 DFS endpoint (RA-GRS)."
  value       = module.storage.secondary_dfs_endpoint
}

output "storage_identity_principal_id" {
  description = "System-Assigned Managed Identity Principal ID of the Storage Account."
  value       = module.storage.identity_principal_id
}

output "storage_containers" {
  description = "Provisioned Blob/ADLS Gen2 containers."
  value       = module.storage.container_names
}

output "lifecycle_policy_id" {
  description = "Resource ID of the Azure Blob Lifecycle Management policy."
  value       = azurerm_storage_management_policy.imaging.id
}

output "lifecycle_policy_json" {
  description = "Azure Blob Lifecycle Management policy JSON structure."
  value       = local.lifecycle_policy_json
}

output "worm_time_based_policies" {
  description = "Configured container-level time-based WORM retention policies."
  value       = module.immutability.time_based_policies
}

output "legal_hold_assignments" {
  description = "Configured container-level Legal Hold tags."
  value       = module.immutability.legal_hold_assignments
}

output "function_managed_identity" {
  description = "User-Assigned Managed Identity details for Azure Functions."
  value = {
    id           = module.identity.id
    name         = module.identity.name
    client_id    = module.identity.client_id
    principal_id = module.identity.principal_id
  }
}

output "function_host_storage_account_name" {
  description = "Dedicated Standard_LRS Storage Account name for Azure Functions runtime."
  value       = azurerm_storage_account.func_host.name
}

output "function_app_name" {
  description = "Flex Consumption Python 3.11 Function App name."
  value       = azurerm_function_app_flex_consumption.imaging.name
}

output "function_app_hostname" {
  description = "Default hostname of the Flex Consumption Function App."
  value       = azurerm_function_app_flex_consumption.imaging.default_hostname
}

output "cosmosdb_account_name" {
  description = "Azure Cosmos DB Serverless account name."
  value       = azurerm_cosmosdb_account.imaging.name
}

output "cosmosdb_endpoint" {
  description = "Azure Cosmos DB Serverless endpoint."
  value       = azurerm_cosmosdb_account.imaging.endpoint
}

output "cosmosdb_database_and_container" {
  description = "Cosmos DB database and container names for DICOM metadata."
  value = {
    database      = azurerm_cosmosdb_sql_database.medical_imaging.name
    container     = azurerm_cosmosdb_sql_container.dicom_metadata.name
    partition_key = "/StudyInstanceUID"
  }
}

output "eventgrid_system_topic_name" {
  description = "Event Grid System Topic bound to the medical imaging Storage Account."
  value       = azurerm_eventgrid_system_topic.imaging.name
}

output "eventgrid_subscription_enabled" {
  description = "Whether the Event Grid BlobCreated subscription to DicomMetadataProcessor is enabled."
  value       = var.enable_eventgrid_function_subscription
}

output "module_statuses" {
  description = "Implementation status across Terraform modules."
  value = {
    resource_group = module.resource_group.status
    storage        = module.storage.status
    immutability   = module.immutability.status
    identity       = module.identity.status
    monitoring     = module.monitoring.status
  }
}
