# 08 – Terraform Infrastructure

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale (POC)
**Date:** 2026-11-27
**Back to:** [docs/README.md](./README.md)

---

## 1. Terraform Version and Providers

```hcl
# terraform/providers.tf
terraform {
  required_version = ">= 1.9.0, < 2.0.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "azurerm" {
  subscription_id = var.subscription_id
  resource_provider_registrations = "none"  # TS-003: skip 40+ RP scans

  features {
    resource_group {
      prevent_deletion_if_contains_resources = false
    }
  }
}
```

| Provider | Version Installed | Purpose |
|---|---|---|
| `hashicorp/azurerm` | `4.81.0` | All Azure resource management |
| `hashicorp/random` | `3.9.1` | Random suffixes for globally unique resource names |

> [!NOTE]
> `resource_provider_registrations = "none"` bypasses the automatic RP scanning that caused `terraform plan` to hang for 60+ seconds in azurerm v4.x (TS-003). All 8 required Resource Providers were manually verified as `Registered` during Phase 1.

---

## 2. Directory Structure (Actual Workspace)

```
terraform/
├── providers.tf          # Provider config, required versions
├── variables.tf          # 25 input variables with validation
├── outputs.tf            # 25+ outputs (names, endpoints, states)
├── main.tf               # locals{}, resource-group module, monitoring module
├── storage.tf            # storage module invocation
├── lifecycle.tf          # azurerm_storage_management_policy (2 rules)
├── identity.tf           # identity module invocation
├── immutability.tf       # immutability module invocation
├── function.tf           # VNet, subnet, func host storage, service plan, Function App
├── cosmosdb.tf           # Cosmos DB account, database, container, SQL role assignment
├── eventgrid.tf          # System Topic + subscription (count gated by variable)
├── terraform.tfvars      # [GITIGNORED] active overrides (enable_eventgrid=true)
├── terraform.tfvars.example  # Template for new deployments
├── terraform.tfstate     # [GITIGNORED] local state file
├── terraform.tfstate.backup  # [GITIGNORED] prior state backup
└── .terraform.lock.hcl   # Provider version pins (committed)

modules/
├── resource-group/
│   ├── main.tf           # azurerm_resource_group
│   ├── outputs.tf        # id, name, location, status
│   └── variables.tf      # name, location, tags
├── storage/
│   ├── main.tf           # azurerm_storage_account + azurerm_storage_container (for_each)
│   ├── outputs.tf        # storage_account_id, name, endpoints, container_ids, container_names
│   └── variables.tf      # 15 variables: prefix, region, enable_ra_grs, containers, firewall, etc.
├── identity/
│   ├── main.tf           # azurerm_user_assigned_identity + 4 azurerm_role_assignment
│   ├── outputs.tf        # id, name, client_id, principal_id, status
│   └── variables.tf      # name, rg, location, imaging_storage_id, func_host_storage_id
├── immutability/
│   ├── main.tf           # azurerm_storage_container_immutability_policy + terraform_data (legal hold)
│   ├── outputs.tf        # time_based_policies, legal_hold_assignments
│   └── variables.tf      # rg, storage_account_name, lock_policies, containers, legal_hold_containers
└── monitoring/
    ├── main.tf           # Log Analytics Workspace + Monitor Workbook (placeholder)
    ├── outputs.tf        # workspace_id, workspace_name, status
    └── variables.tf      # workspace_name, workbook_name, rg, location, tags
```

---

## 3. Key Variables

| Variable | Type | Default | Description |
|---|---|---|---|
| `subscription_id` | `string` | `null` | Azure Subscription ID (from env var or tfvars) |
| `project_name` | `string` | `"medimg"` | Short identifier; must match `^[a-z0-9]{2,10}$` |
| `environment` | `string` | `"poc"` | One of: `poc`, `dev`, `uat`, `prod` |
| `primary_region` | `string` | `"centralindia"` | Primary Azure region |
| `secondary_region` | `string` | `"southindia"` | RA-GRS paired region |
| `enable_ra_grs` | `bool` | `true` | Use Read-Access Geo-Redundant Storage |
| `worm_retention_days` | `number` | `2555` | WORM retention (1–146000 days) |
| `lifecycle_cool_days` | `number` | `180` | Days before tier to Cool |
| `lifecycle_cold_days` | `number` | `540` | Days before tier to Cold |
| `lifecycle_delete_days` | `number` | `2555` | Days before delete eligibility |
| `worm_lock_policies` | `bool` | `false` | **Keep false** unless testing irreversible lock |
| `legal_hold_tags` | `list(string)` | `["CASE2026POC"]` | Legal Hold tags for `compliance-hold` |
| `enable_eventgrid_function_subscription` | `bool` | `false` | Enable Event Grid subscription (set true AFTER code deploy) |
| `shared_access_key_enabled` | `bool` | `true` | Shared Key fallback (set false in production) |
| `network_default_action` | `string` | `"Deny"` | Storage firewall default action |
| `allowed_ip_ranges` | `list(string)` | `[]` | Allowlisted public IPs (empty = workstation blocked) |
| `function_instance_memory_mb` | `number` | `2048` | Flex Consumption instance memory |
| `function_max_instances` | `number` | `40` | Maximum scale-out instances |
| `blob_soft_delete_days` | `number` | `7` | Blob soft-delete retention |
| `container_soft_delete_days` | `number` | `7` | Container soft-delete retention |

---

## 4. Naming Convention

Defined in `main.tf` locals:

```hcl
locals {
  name_prefix    = "${var.project_name}-${var.environment}"  # = "medimg-poc"
  storage_prefix = lower(replace("${var.project_name}${var.environment}", "/[^a-zA-Z0-9]/", ""))  # = "medimgpoc"

  naming = {
    resource_group   = "rg-${local.name_prefix}-${var.primary_region}"  # rg-medimg-poc-centralindia
    storage_imaging  = "st${local.storage_prefix}img"                    # stmedimgpocimg + {suffix}
    storage_funchost = "st${local.storage_prefix}fn"                     # stmedimgpocfn + {suffix}
    managed_identity = "id-${local.name_prefix}-func"                    # id-medimg-poc-func
    function_app     = "func-${local.name_prefix}"                       # func-medimg-poc + {suffix}
    service_plan     = "asp-${local.name_prefix}"                        # asp-medimg-poc
    eventgrid_topic  = "evgt-${local.name_prefix}"                       # evgt-medimg-poc
    cosmos_account   = "cosmos-${local.name_prefix}"                     # cosmos-medimg-poc + {suffix}
  }
}
```

Random suffixes (`ixxbu9`, `dq0qhr`, `x7lz4j`) are generated by `random_string` resources and stored in Terraform state, ensuring name stability across plan/apply cycles.

---

## 5. Plan/Apply History

| Phase | Plan Result | Apply Result | Key Resources |
|---|---|---|---|
| Phase 2 | `0 to add` (validate only) | — | Providers initialized |
| Phase 3 | `6 to add, 0 to change, 0 to destroy` | ✅ Success | RG, storage account, 3 containers |
| Phase 4 | `4 to add, 0 to change, 0 to destroy` | ✅ Success | 3 more containers, lifecycle policy |
| Phase 5 | `4 to add, 0 to change, 0 to destroy` | ✅ Success | worm-poc container, 2 WORM policies, Legal Hold |
| Phase 6 (initial) | `18 to add, 1 to change, 0 to destroy` | ⚠️ Partial (TS-006) | Stopped on func host storage |
| Phase 6 (recovery) | `5 to add, 0 to change, 0 to destroy` | ✅ Success | Func host storage, deployments, RBAC ×3, Function App |
| Phase 6 (code deploy) | — (az CLI, not Terraform) | ✅ Success | DicomMetadataProcessor deployed |
| Phase 7 | `1 to add, 0 to change, 0 to destroy` | ✅ Success | Event Grid subscription |
| Post Phase 7 | **`No changes`** | — | 29 resources match configuration |

---

## 6. Event Grid Two-Step Deployment

This pattern was required because Event Grid validates the `azure_function_endpoint` **synchronously at Terraform apply time**:

```hcl
# terraform/eventgrid.tf
resource "azurerm_eventgrid_system_topic_event_subscription" "dicom_created" {
  count = var.enable_eventgrid_function_subscription ? 1 : 0  # Gated!
  # ...
}
```

**Deployment sequence:**

```
Step 1: enable_eventgrid_function_subscription = false (default)
        terraform apply  → creates System Topic only; NO subscription
                         → "Plan: 0 to add" for subscription

Step 2: az functionapp deployment source config-zip --build-remote true
        → deploys DicomMetadataProcessor code to Function App
        → function endpoint becomes available and responds to validation

Step 3: Set enable_eventgrid_function_subscription = true in terraform.tfvars
        terraform plan   → "Plan: 1 to add" (subscription)
        terraform apply  → creates subscription; Event Grid validates endpoint → succeeds
```

---

## 7. `lifecycle ignore_changes` — TS-007 Fix

```hcl
# terraform/function.tf
resource "azurerm_function_app_flex_consumption" "imaging" {
  # ...
  lifecycle {
    ignore_changes = [
      app_settings["AzureWebJobsStorage"]
    ]
  }
}
```

**Problem:** `azurerm` v4.x / ARM injects `AzureWebJobsStorage=AccountKey=` (empty Shared Key string) alongside the correct `AzureWebJobsStorage__credential=managedidentity`. The Functions host evaluates the `AccountKey=` variant first and fails with `403 AuthenticationFailed` (MAC signature mismatch). This is tracked as [hashicorp/terraform-provider-azurerm #29149](https://github.com/hashicorp/terraform-provider-azurerm/issues/29149) and [Azure/azure-functions-host #12114](https://github.com/Azure/azure-functions-host/issues/12114).

**Fix:** Delete the empty `AzureWebJobsStorage` setting via `az functionapp config appsettings delete`, then instruct Terraform to ignore this specific key so it is not re-injected on future `terraform apply` runs.

---

## 8. Key Terraform Code Examples

### Function App (key sections)

```hcl
resource "azurerm_function_app_flex_consumption" "imaging" {
  name                = "${local.naming.function_app}-${random_string.func_suffix.result}"
  resource_group_name = module.resource_group.name
  location            = module.resource_group.location
  service_plan_id     = azurerm_service_plan.func.id

  runtime_name          = "python"
  runtime_version       = "3.11"
  https_only            = true
  instance_memory_in_mb = var.function_instance_memory_mb
  maximum_instance_count = var.function_max_instances
  webdeploy_publish_basic_authentication_enabled = false

  storage_container_type            = "blobContainer"
  storage_authentication_type       = "UserAssignedIdentity"
  storage_user_assigned_identity_id = module.identity.id
  virtual_network_subnet_id         = azurerm_subnet.func_integration.id

  identity {
    type         = "UserAssigned"
    identity_ids = [module.identity.id]
  }

  app_settings = {
    "AzureWebJobsStorage__credential"      = "managedidentity"
    "AzureWebJobsStorage__clientId"        = module.identity.client_id
    "IMAGING_STORAGE_BLOB_ENDPOINT"        = module.storage.primary_blob_endpoint
    "COSMOS_ENDPOINT"                      = azurerm_cosmosdb_account.imaging.endpoint
    "COSMOS_DATABASE_NAME"                 = azurerm_cosmosdb_sql_database.medical_imaging.name
    "COSMOS_CONTAINER_NAME"                = azurerm_cosmosdb_sql_container.dicom_metadata.name
    "MANAGED_IDENTITY_CLIENT_ID"           = module.identity.client_id
    "ALLOWED_SOURCE_CONTAINERS"            = "raw-imaging"
  }

  lifecycle {
    ignore_changes = [app_settings["AzureWebJobsStorage"]]
  }
}
```

### Cosmos DB (key sections)

```hcl
resource "azurerm_cosmosdb_account" "imaging" {
  local_authentication_enabled      = false
  is_virtual_network_filter_enabled = true

  capabilities { name = "EnableServerless" }
  consistency_policy { consistency_level = "Session" }

  virtual_network_rule {
    id = azurerm_subnet.func_integration.id
  }
}

resource "azurerm_cosmosdb_sql_container" "dicom_metadata" {
  name                  = "DicomMetadata"
  partition_key_paths   = ["/StudyInstanceUID"]
  partition_key_version = 2
}
```

---

## 9. Terraform State

| Property | Value |
|---|---|
| Backend | Local (`terraform/terraform.tfstate`) |
| Gitignored | Yes (`*.tfstate`, `*.tfstate.backup` in `.gitignore`) |
| Last plan | `No changes. Your infrastructure matches the configuration.` |
| Resource count | 29 managed resources |

**Production recommendation:** Migrate to Azure Storage backend:

```hcl
terraform {
  backend "azurerm" {
    resource_group_name  = "rg-terraform-state"
    storage_account_name = "sttfstateprod"
    container_name       = "tfstate"
    key                  = "medimg-poc.tfstate"
  }
}
```

---

*Next: [09 – DICOM Processing Workflow](./09-DICOM-Processing-Workflow.md)*
