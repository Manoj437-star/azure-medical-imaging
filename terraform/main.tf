locals {
  name_prefix    = "${var.project_name}-${var.environment}"
  storage_prefix = lower(replace("${var.project_name}${var.environment}", "/[^a-zA-Z0-9]/", ""))

  naming = {
    resource_group   = "rg-${local.name_prefix}-${var.primary_region}"
    storage_imaging  = "st${local.storage_prefix}img"
    storage_funchost = "st${local.storage_prefix}fn"
    managed_identity = "id-${local.name_prefix}-func"
    log_analytics    = "law-${local.name_prefix}"
    workbook         = "wb-${local.name_prefix}-lifecycle"
    function_app     = "func-${local.name_prefix}"
    service_plan     = "asp-${local.name_prefix}"
    eventgrid_topic  = "evgt-${local.name_prefix}"
    cosmos_account   = "cosmos-${local.name_prefix}"
    logic_app        = "logic-${local.name_prefix}-notify"
  }

  common_tags = merge(
    {
      Project            = "azure-medical-imaging-poc"
      Environment        = var.environment
      PrimaryRegion      = var.primary_region
      SecondaryRegion    = var.secondary_region
      Owner              = var.owner
      CostCenter         = var.cost_center
      ComplianceScope    = var.compliance_scope
      DataClassification = "Synthetic-Non-PHI"
      ManagedBy          = "Terraform"
    },
    var.tags
  )
}

module "resource_group" {
  source = "./modules/resource-group"

  name     = local.naming.resource_group
  location = var.primary_region
  tags     = local.common_tags
}

module "monitoring" {
  source = "./modules/monitoring"

  workspace_name      = local.naming.log_analytics
  workbook_name       = local.naming.workbook
  resource_group_name = module.resource_group.name
  location            = module.resource_group.location
  tags                = local.common_tags
}
