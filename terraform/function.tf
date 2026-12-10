resource "random_string" "func_suffix" {
  length  = 6
  upper   = false
  special = false
}

# Regional VNet & delegated subnet for Flex Consumption private Service Endpoint access
# to Medical Imaging Storage, Function Host Storage, and Cosmos DB Serverless.
resource "azurerm_virtual_network" "func_vnet" {
  name                = "vnet-${local.name_prefix}"
  address_space       = ["10.20.0.0/16"]
  location            = module.resource_group.location
  resource_group_name = module.resource_group.name
  tags                = local.common_tags
}

resource "azurerm_subnet" "func_integration" {
  name                 = "snet-${local.name_prefix}-func"
  resource_group_name  = module.resource_group.name
  virtual_network_name = azurerm_virtual_network.func_vnet.name
  address_prefixes     = ["10.20.1.0/24"]
  service_endpoints    = ["Microsoft.Storage", "Microsoft.AzureCosmosDB"]

  delegation {
    name = "flex-consumption-delegation"

    service_delegation {
      name    = "Microsoft.App/environments"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

# Dedicated Storage Account for Azure Functions runtime (separate from medical imaging ADLS Gen2).
resource "azurerm_storage_account" "func_host" {
  name                     = substr("${local.naming.storage_funchost}${random_string.func_suffix.result}", 0, 24)
  resource_group_name      = module.resource_group.name
  location                 = module.resource_group.location
  account_kind             = "StorageV2"
  account_tier             = "Standard"
  account_replication_type = "LRS"
  access_tier              = "Hot"

  https_traffic_only_enabled      = true
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  public_network_access_enabled   = true
  default_to_oauth_authentication = true
  shared_access_key_enabled       = true

  network_rules {
    default_action             = var.network_default_action
    bypass                     = ["AzureServices", "Logging", "Metrics"]
    ip_rules                   = var.allowed_ip_ranges
    virtual_network_subnet_ids = [azurerm_subnet.func_integration.id]
  }

  tags = local.common_tags
}

resource "azurerm_storage_container" "func_deployments" {
  name                  = "deployments"
  storage_account_id    = azurerm_storage_account.func_host.id
  container_access_type = "private"
}

resource "azurerm_service_plan" "func" {
  name                = local.naming.service_plan
  resource_group_name = module.resource_group.name
  location            = module.resource_group.location
  os_type             = "Linux"
  sku_name            = "FC1"
  tags                = local.common_tags
}

resource "azurerm_function_app_flex_consumption" "imaging" {
  name                = "${local.naming.function_app}-${random_string.func_suffix.result}"
  resource_group_name = module.resource_group.name
  location            = module.resource_group.location
  service_plan_id     = azurerm_service_plan.func.id

  runtime_name                                   = "python"
  runtime_version                                = "3.11"
  https_only                                     = true
  instance_memory_in_mb                          = var.function_instance_memory_mb
  maximum_instance_count                         = var.function_max_instances
  webdeploy_publish_basic_authentication_enabled = false

  storage_container_type            = "blobContainer"
  storage_container_endpoint        = "${azurerm_storage_account.func_host.primary_blob_endpoint}${azurerm_storage_container.func_deployments.name}"
  storage_authentication_type       = "UserAssignedIdentity"
  storage_user_assigned_identity_id = module.identity.id
  virtual_network_subnet_id         = azurerm_subnet.func_integration.id

  identity {
    type         = "UserAssigned"
    identity_ids = [module.identity.id]
  }

  site_config {}

  app_settings = {
    "AzureWebJobsStorage__blobServiceUri"  = azurerm_storage_account.func_host.primary_blob_endpoint
    "AzureWebJobsStorage__queueServiceUri" = azurerm_storage_account.func_host.primary_queue_endpoint
    "AzureWebJobsStorage__tableServiceUri" = azurerm_storage_account.func_host.primary_table_endpoint
    "AzureWebJobsStorage__credential"      = "managedidentity"
    "AzureWebJobsStorage__clientId"        = module.identity.client_id
    "IMAGING_STORAGE_BLOB_ENDPOINT"        = module.storage.primary_blob_endpoint
    "COSMOS_ENDPOINT"                      = azurerm_cosmosdb_account.imaging.endpoint
    "COSMOS_DATABASE_NAME"                 = azurerm_cosmosdb_sql_database.medical_imaging.name
    "COSMOS_CONTAINER_NAME"                = azurerm_cosmosdb_sql_container.dicom_metadata.name
    "MANAGED_IDENTITY_CLIENT_ID"           = module.identity.client_id
    "ALLOWED_SOURCE_CONTAINERS"            = "raw-imaging"
  }

  tags = local.common_tags

  lifecycle {
    ignore_changes = [
      app_settings["AzureWebJobsStorage"]
    ]
  }

  depends_on = [
    module.identity,
    azurerm_cosmosdb_sql_role_assignment.func_contributor,
    azurerm_storage_container.func_deployments
  ]
}
