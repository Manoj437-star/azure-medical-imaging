resource "azurerm_eventgrid_system_topic" "imaging" {
  name                = local.naming.eventgrid_topic
  resource_group_name = module.resource_group.name
  location            = module.resource_group.location
  source_resource_id  = module.storage.storage_account_id
  topic_type          = "Microsoft.Storage.StorageAccounts"

  identity {
    type = "SystemAssigned"
  }

  tags = local.common_tags
}

# Gated by enable_eventgrid_function_subscription (default false) because Event Grid validates
# azure_function_endpoint synchronously at creation time and requires DicomMetadataProcessor
# code to be deployed on the Function App first.
resource "azurerm_eventgrid_system_topic_event_subscription" "dicom_created" {
  count = var.enable_eventgrid_function_subscription ? 1 : 0

  name                = "evgs-dicom-created-raw-imaging"
  system_topic        = azurerm_eventgrid_system_topic.imaging.name
  resource_group_name = module.resource_group.name

  event_delivery_schema = "EventGridSchema"
  included_event_types  = ["Microsoft.Storage.BlobCreated"]

  subject_filter {
    subject_begins_with = "/blobServices/default/containers/raw-imaging/"
    subject_ends_with   = ".dcm"
    case_sensitive      = false
  }

  azure_function_endpoint {
    function_id                       = "${azurerm_function_app_flex_consumption.imaging.id}/functions/DicomMetadataProcessor"
    max_events_per_batch              = 1
    preferred_batch_size_in_kilobytes = 64
  }

  retry_policy {
    max_delivery_attempts = 5
    event_time_to_live    = 1440
  }
}
