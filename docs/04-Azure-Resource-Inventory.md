# 04 – Azure Resource Inventory

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale (POC)
**Date:** 2026-11-27 | **Terraform State:** 29 resources – `No changes` confirmed post Phase 7
**Back to:** [docs/README.md](./README.md)

---

## 1. Resource Group

| Property | Value |
|---|---|
| Name | `rg-medimg-poc-centralindia` |
| Location | `centralindia` |
| Terraform address | `module.resource_group.azurerm_resource_group.this` |
| Provisioning State | `Succeeded` |

---

## 2. Full Resource Inventory

| # | Resource Name | Azure Type | Terraform Address | Region | Key Properties |
|---|---|---|---|---|---|
| 1 | `rg-medimg-poc-centralindia` | Resource Group | `module.resource_group.azurerm_resource_group.this` | centralindia | — |
| 2 | `stmedimgpocimgixxbu9` | Storage Account (Imaging) | `module.storage.azurerm_storage_account.imaging` | centralindia | StorageV2, Standard_RAGRS, HNS=true, TLS1.2, HTTPS-only, PublicBlob=false, defaultOAuth=true, SystemAssigned MI |
| 3 | `raw-imaging` container | Blob Container | `module.storage.azurerm_storage_container.containers["raw-imaging"]` | — | PublicAccess=None; DICOM ingestion |
| 4 | `hot-archive` container | Blob Container | `module.storage.azurerm_storage_container.containers["hot-archive"]` | — | PublicAccess=None; lifecycle tiering |
| 5 | `cold-archive` container | Blob Container | `module.storage.azurerm_storage_container.containers["cold-archive"]` | — | PublicAccess=None; lifecycle tiering |
| 6 | `compliance-hold` container | Blob Container | `module.storage.azurerm_storage_container.containers["compliance-hold"]` | — | PublicAccess=None; WORM + Legal Hold |
| 7 | `rehydration-test` container | Blob Container | `module.storage.azurerm_storage_container.containers["rehydration-test"]` | — | PublicAccess=None; demo only |
| 8 | `archive-demo` container | Blob Container | `module.storage.azurerm_storage_container.containers["archive-demo"]` | — | PublicAccess=None; Archive demo |
| 9 | `worm-poc` container | Blob Container | `module.storage.azurerm_storage_container.containers["worm-poc"]` | — | PublicAccess=None; WORM demo |
| 10 | `managementPolicies/default` | Blob Lifecycle Policy | `azurerm_storage_management_policy.imaging` | — | 2 rules; Hot→Cool(180d)→Cold(540d)→Delete(2555d) |
| 11 | `worm-poc` immutability policy | Container Immutability Policy | `module.immutability.azurerm_storage_container_immutability_policy.time_based["worm-poc"]` | — | 2555 days, State=Unlocked, ProtectedAppendWrites=false |
| 12 | `compliance-hold` immutability policy | Container Immutability Policy | `module.immutability.azurerm_storage_container_immutability_policy.time_based["compliance-hold"]` | — | 2555 days, State=Unlocked, ProtectedAppendWrites=false |
| 13 | Legal Hold `case2026poc` | Container Legal Hold | `module.immutability.terraform_data.legal_hold["compliance-hold"]` | — | hasLegalHold=true; ARM-level (not blob metadata) |
| 14 | `id-medimg-poc-func` | User-Assigned Managed Identity | `module.identity.azurerm_user_assigned_identity.func` | centralindia | ClientId: `2b0ab27c-587b-4510-a73a-ee03de3a2c3f`; PrincipalId: `1dded4c7-81e9-4729-a0ac-39e9bb042ad5` |
| 15 | RBAC: Blob Contributor on imaging | Role Assignment | `module.identity.azurerm_role_assignment.imaging_blob_contributor` | — | `Storage Blob Data Contributor` on `stmedimgpocimgixxbu9`; principal: id-medimg-poc-func |
| 16 | RBAC: Blob Owner on func host | Role Assignment | `module.identity.azurerm_role_assignment.funchost_blob_owner` | — | `Storage Blob Data Owner` on `stmedimgpocfndq0qhr` |
| 17 | RBAC: Queue Contributor on func host | Role Assignment | `module.identity.azurerm_role_assignment.funchost_queue_contributor` | — | `Storage Queue Data Contributor` on `stmedimgpocfndq0qhr` |
| 18 | RBAC: Table Contributor on func host | Role Assignment | `module.identity.azurerm_role_assignment.funchost_table_contributor` | — | `Storage Table Data Contributor` on `stmedimgpocfndq0qhr` |
| 19 | `vnet-medimg-poc` | Virtual Network | `azurerm_virtual_network.func_vnet` | centralindia | `10.20.0.0/16` |
| 20 | `snet-medimg-poc-func` | Subnet | `azurerm_subnet.func_integration` | — | `10.20.1.0/24`; delegation `Microsoft.App/environments`; SE: `Microsoft.Storage`, `Microsoft.AzureCosmosDB` |
| 21 | `stmedimgpocfndq0qhr` | Storage Account (Func Host) | `azurerm_storage_account.func_host` | centralindia | Standard_LRS, HNS=false, TLS1.2, HTTPS-only, shared_access_key=true |
| 22 | `deployments` container | Blob Container | `azurerm_storage_container.func_deployments` | — | PublicAccess=None; function deployment package storage |
| 23 | `asp-medimg-poc` | App Service Plan | `azurerm_service_plan.func` | centralindia | SKU=FC1, OS=Linux |
| 24 | `func-medimg-poc-dq0qhr` | Function App (Flex Consumption) | `azurerm_function_app_flex_consumption.imaging` | centralindia | Python 3.11, HTTPS-only, 2048MB instance, max 40 instances, UserAssigned MI, VNet integrated |
| 25 | `cosmos-medimg-poc-x7lz4j` | Cosmos DB Account | `azurerm_cosmosdb_account.imaging` | centralindia | Serverless, Session consistency, local_authentication_enabled=false, VNet filter |
| 26 | `MedicalImagingDB` | Cosmos SQL Database | `azurerm_cosmosdb_sql_database.medical_imaging` | — | Serverless (inherits account) |
| 27 | `DicomMetadata` | Cosmos SQL Container | `azurerm_cosmosdb_sql_container.dicom_metadata` | — | partition_key=/StudyInstanceUID, v2 |
| 28 | Cosmos SQL Role Assignment | Cosmos Role Assignment | `azurerm_cosmosdb_sql_role_assignment.func_contributor` | — | `Cosmos DB Built-in Data Contributor` (`00000000-0000-0000-0000-000000000002`); principal: id-medimg-poc-func |
| 29 | `evgt-medimg-poc` | Event Grid System Topic | `azurerm_eventgrid_system_topic.imaging` | centralindia | Source: `stmedimgpocimgixxbu9`; type: `Microsoft.Storage.StorageAccounts`; SystemAssigned MI |
| 30 | `evgs-dicom-created-raw-imaging` | Event Grid Subscription | `azurerm_eventgrid_system_topic_event_subscription.dicom_created[0]` | — | `BlobCreated`, filter: `raw-imaging/*.dcm`, endpoint: `DicomMetadataProcessor`, retry: 5×/24hr |

> [!NOTE]
> Resource count 30 includes the Event Grid subscription counted separately from the System Topic. Terraform state tracks 29 resources (the subscription is `count=1` indexed). Random string suffixes (`ixxbu9`, `dq0qhr`, `x7lz4j`) are managed by Terraform `random_string` resources not listed above.

---

## 3. RBAC Summary

| Principal | Role | Scope | Purpose |
|---|---|---|---|
| `id-medimg-poc-func` (PrincipalId: `1dded4c7-...`) | Storage Blob Data Contributor | `stmedimgpocimgixxbu9` | Read DICOM blobs; write `x-ms-meta-*` lifecycle metadata; WORM still blocks delete |
| `id-medimg-poc-func` | Storage Blob Data Owner | `stmedimgpocfndq0qhr` | Function host storage blob operations (locks, secrets) |
| `id-medimg-poc-func` | Storage Queue Data Contributor | `stmedimgpocfndq0qhr` | Function host queue operations (triggers) |
| `id-medimg-poc-func` | Storage Table Data Contributor | `stmedimgpocfndq0qhr` | Function host table operations (checkpoints) |
| `id-medimg-poc-func` | Cosmos DB Built-in Data Contributor (`00000000-0000-0000-0000-000000000002`) | `cosmos-medimg-poc-x7lz4j` | Create/read Cosmos SQL documents; `local_authentication_enabled=false` enforces this path |

---

## 4. Network Topology

```
vnet-medimg-poc (10.20.0.0/16)
└── snet-medimg-poc-func (10.20.1.0/24)
    ├── Delegation: Microsoft.App/environments  (Flex Consumption requirement)
    ├── Service Endpoint: Microsoft.Storage
    └── Service Endpoint: Microsoft.AzureCosmosDB

Storage Account VNet Rules:
  stmedimgpocimgixxbu9  → allow snet-medimg-poc-func  [state: Succeeded]
  stmedimgpocfndq0qhr   → allow snet-medimg-poc-func  [state: Succeeded]

Cosmos DB VNet Rule:
  cosmos-medimg-poc-x7lz4j → allow snet-medimg-poc-func  [is_virtual_network_filter_enabled=true]

Firewall default action:
  stmedimgpocimgixxbu9:  defaultAction=Deny, ipRules=[]
  stmedimgpocfndq0qhr:   defaultAction=Deny, ipRules=[]
  cosmos-medimg-poc-x7lz4j: ip_range_filter=[] (from var.allowed_ip_ranges)
```

---

## 5. Storage Account Endpoints

| Account | Primary Blob | Secondary Blob (RA-GRS) | Primary DFS | Secondary DFS |
|---|---|---|---|---|
| `stmedimgpocimgixxbu9` | `https://stmedimgpocimgixxbu9.blob.core.windows.net/` | `https://stmedimgpocimgixxbu9-secondary.blob.core.windows.net/` | `https://stmedimgpocimgixxbu9.dfs.core.windows.net/` | `https://stmedimgpocimgixxbu9-secondary.dfs.core.windows.net/` |
| `stmedimgpocfndq0qhr` | `https://stmedimgpocfndq0qhr.blob.core.windows.net/` | — (LRS only) | — | — |

---

## 6. Resource Tagging (All Resources)

All taggable resources share `local.common_tags` defined in `terraform/main.tf`:

| Tag Key | Value |
|---|---|
| `Project` | `azure-medical-imaging-poc` |
| `Environment` | `poc` |
| `PrimaryRegion` | `centralindia` |
| `SecondaryRegion` | `southindia` |
| `Owner` | `l2-devops-team` |
| `CostCenter` | `healthcare-imaging-poc` |
| `ComplianceScope` | `HIPAA-Aligned-POC-Synthetic` |
| `DataClassification` | `Synthetic-Non-PHI` |
| `ManagedBy` | `Terraform` |

---

## 7. Terraform State

| Property | Value |
|---|---|
| Backend | Local (`terraform/terraform.tfstate`) |
| State file | `d:\DevOps\azure-medical-imaging-poc\terraform\terraform.tfstate` |
| Last verified | `No changes. Your infrastructure matches the configuration.` (post Phase 7) |
| Lock file | `.terraform.lock.hcl` (provider version pins) |

> [!WARNING]
> Local Terraform state has no remote locking. In production, use an Azure Storage Account backend with blob-level soft delete enabled and Azure table storage for state locking.

---

*Next: [05 – Blob Lifecycle Management](./05-Blob-Lifecycle-Management.md)*
