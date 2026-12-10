# Deployment Guide & Live Deployment Log

> [!NOTE]
> This file documents the step-by-step deployment procedure and maintains an auditable log of every phase executed in this workspace.
> **Rule:** Billable Azure resources are only deployed after explicit user approval.

---

## Prerequisites Verified

- **Terraform:** `v1.13.4` (`windows_amd64`)
- **Python:** `3.11.9`
- **Git:** `2.51.2.windows.1`
- **Azure CLI (`az`):** Authenticated to `Azure subscription 1` (`Enabled`)
- **Primary / Secondary Regions:** `centralindia` (Central India) ↔ `southindia` (South India)

---

## Live Deployment Log

| Phase | Timestamp (IST) | Action | Outcome | Notes |
|---|---|---|---|---|
| Phase 1 | 2026-11-26 22:58 | Checked local CLI tools (`terraform`, `python`, `git`, `func`, `az`) | Passed (`func` missing) | `Terraform v1.13.4`, `Python 3.11.9`, `Git 2.51.2`; `func` not in PATH |
| Phase 1 | 2026-11-26 23:02 | Created `docs/architecture.md` | Completed | Verified ADLS Gen2 HNS + Container WORM + RA-GRS compatibility |
| Phase 1 | 2026-11-26 23:36 | Verified `az account show` and `centralindia` ↔ `southindia` paired regions | Passed | Subscription `Enabled`; paired regions verified |
| Phase 1 | 2026-11-26 23:18 | Check Resource Provider registrations & RBAC roles | Passed | All 8 providers (`Microsoft.Storage`, `Microsoft.EventGrid`, `Microsoft.Web`, `Microsoft.DocumentDB`, `Microsoft.Logic`, `Microsoft.OperationalInsights`, `microsoft.insights`, `Microsoft.PolicyInsights`) are `Registered`; subscription `Owner` role present. |
| Phase 2 | 2026-11-26 23:27 | Created modular Terraform root + 4 module scaffolds (`resource-group`, `storage`, `identity`, `monitoring`); ran `terraform fmt`, `terraform init`, `terraform validate` | Passed | `hashicorp/azurerm v4.81.0` & `hashicorp/random v3.9.1` initialized; zero Azure resources deployed. |
| Phase 3 | 2026-11-26 23:34 | Implemented `resource-group` and `storage` modules (ADLS Gen2, RA-GRS, TLS 1.2, HTTPS-only, SystemAssigned MI, 3 containers) + `storage.tf`; ran `terraform fmt` and `terraform validate` | Passed (Validate) / Blocked (Plan) | `terraform validate` passed (`Success! The configuration is valid.`). `terraform plan` blocked on `az account get-access-token --scope https://management.azure.com/.default` hang (see TS-004). |
| Phase 3 (Hardening) | 2026-11-26 23:55 | Re-verified Step 1 auth (`az account show` OK, `--scope` token still stalled); hardened Storage firewall default to `default_action = "Deny"` with `allowed_ip_ranges = []`; created `README.md` | Stopped at Step 1 | External workstation access will be blocked until approved IP/CIDR is supplied in `allowed_ip_ranges`. `terraform plan -out=tfplan` awaits Azure CLI login refresh. |
| Phase 3 (Plan) | 2026-11-27 12:59 | Verified auth (`expiresOn: 2026-11-27 14:27:14`), ran `fmt`, `validate`, `terraform plan -out=tfplan`, `terraform show tfplan` | Passed | `Plan: 6 to add, 0 to change, 0 to destroy.` |
| Phase 3 (Apply) | 2026-11-27 13:05 | Executed `terraform apply "tfplan"` and verified live resources via Azure CLI | Passed | `Apply complete! Resources: 6 added, 0 changed, 0 destroyed.` Deployed `rg-medimg-poc-centralindia` and `stmedimgpocimgixxbu9` (`Standard_RAGRS`, `isHnsEnabled=true`, firewall `Deny`, 3 private containers). |
| Phase 4 (Plan) | 2026-11-27 13:24 | Added `hot-archive`, `cold-archive`, `archive-demo` + `terraform/lifecycle.tf` (`azurerm_storage_management_policy.imaging`); ran `fmt`, `validate`, `terraform plan -out=tfplan` | Passed | `Plan: 4 to add, 0 to change, 0 to destroy.` |
| Phase 4 (Apply) | 2026-11-27 13:27 | Executed `terraform apply "tfplan"` and verified 6 private containers + Lifecycle Management policy via Azure CLI | Passed | `Apply complete! Resources: 4 added, 0 changed, 0 destroyed.` Verified 6 containers (`PublicAccess: None`), `180`/`540`/`2555` rules on production containers, no delete on `compliance-hold`, and `archive-demo` excluded. |
| Phase 5 (Plan) | 2026-11-27 13:31 | Added `modules/immutability`, `immutability.tf`, `worm-poc` container, unlocked 2555d WORM (`worm-poc`, `compliance-hold`), Legal Hold `CASE2026POC` (`compliance-hold`); ran `get`, `fmt`, `validate`, `terraform plan -out=tfplan` | Passed | `Plan: 4 to add, 0 to change, 0 to destroy.` |
| Phase 5 (Apply) | 2026-11-27 13:37 | Executed `terraform apply "tfplan"` and verified control-plane WORM & Legal Hold state via Azure CLI (`defaultAction: Deny`, `ipRules: []`) | Passed (Control Plane) | `Apply complete! Resources: 4 added, 0 changed, 0 destroyed.` Both 2555d WORM policies verified `Unlocked`; Legal Hold `case2026poc` active (`hasLegalHold: true`) on `compliance-hold`. Data-plane deletion prevention not yet tested (`allowed_ip_ranges = []`). |
| Phase 6 (Plan) | 2026-11-27 13:47 | Created `functions/` (Python 3.11 + `pydicom`), `identity.tf`, `function.tf` (Flex Consumption `FC1` + VNet), `cosmosdb.tf` (Serverless), `eventgrid.tf`; registered `Microsoft.App`; ran `fmt`, `validate`, `terraform plan -out=tfplan` | Passed | `Plan: 18 to add, 1 to change, 0 to destroy.` |
| Phase 6 (Apply) | 2026-11-27 13:57 | Executed `terraform apply "tfplan"` | Partial / Stopped (`TS-006`) | Created Identity, VNet/Subnet, Imaging Storage VNet rule, App Service Plan (`FC1`), Cosmos DB Serverless (`MedicalImagingDB`/`DicomMetadata` + RBAC), Event Grid System Topic (`evgt-medimg-poc`). Stopped on `stmedimgpocfndq0qhr` (`403 KeyBasedAuthenticationNotPermitted`); `func_deployments`, `funchost_*` RBAC, and `azurerm_function_app_flex_consumption.imaging` not yet created. |
| Phase 6 (Recovery Plan) | 2026-11-27 14:03 | Verified `stmedimgpocfndq0qhr` healthy (`Succeeded`), enabled `--allow-shared-key-access true` (preserving `Deny` & `ipRules: []`), ran `terraform untaint azurerm_storage_account.func_host`, `fmt`, `validate`, `terraform plan -out=tfplan` | Passed | `Plan: 5 to add, 0 to change, 0 to destroy.` |
| Phase 6 (Apply) | 2026-11-27 14:06 | Executed `terraform apply "tfplan"` and verified all 10 infrastructure & RBAC checks via Azure CLI | Passed (Infrastructure) | `Apply complete! Resources: 5 added, 0 changed, 0 destroyed.` Provisioned `deployments` container, 3 host RBAC roles, and `func-medimg-poc-dq0qhr` (`FC1`, Python 3.11, `HttpsOnly: true`, `UserAssignedIdentity`). Function code publish & Event Grid subscription await separate confirmation. |
| Phase 6 (App Code Deploy) | 2026-11-27 15:14 | Verified Python 3.11 code & dependencies in `functions/.venv`, packaged `functions/deploy_package.zip` (added `functions/.funcignore` and `functions/test_dicom_processor.py`), ran `az functionapp deployment source config-zip --build-remote true`, and inspected host runtime status | Partial / Blocked at Host Startup (`TS-007`) | Remote build succeeded (`cecd8aa0-b40e-4451-9605-b41e74c91e83`, `"status": "BuildSuccessful"`) and `func-medimg-poc-dq0qhr/DicomMetadataProcessor` (`eventGridTrigger`, Python) is registered. CLI exited `1` (`Failed to fetch host key`) and `hostruntime/admin/host/status` is `"Error"` (`403 AuthenticationFailed` on `/stmedimgpocfndq0qhr/azure-webjobs-secrets`) because `AzureWebJobsStorage` contains an empty `AccountKey=`, shadowing `AzureWebJobsStorage__credential = managedidentity`. Event Grid remains disabled. |
| Phase 6 (Host Auth Cleanup) | 2026-11-27 15:19 | Backed up/verified Managed Identity settings, deleted only `AzureWebJobsStorage`, added narrow `lifecycle { ignore_changes = [app_settings["AzureWebJobsStorage"]] }` to `terraform/function.tf`, restarted `func-medimg-poc-dq0qhr`, and verified host runtime | Passed (Host Running) | All 11 Managed Identity & app settings preserved (`AzureWebJobsStorage__credential = managedidentity`). `hostruntime/admin/host/status` is `"Running"` (extension bundle `4.41.2`, no errors), `DicomMetadataProcessor` registered, `cosmos-medimg-poc-x7lz4j` `Succeeded`, and Event Grid remains disabled awaiting Phase 7 approval. |
| Phase 7 (Event Grid Plan) | 2026-11-27 15:31 | Set `enable_eventgrid_function_subscription = true` in gitignored `terraform/terraform.tfvars` and ran `terraform -chdir=terraform plan -no-color -out=tfplan` | Passed | `Plan: 1 to add, 0 to change, 0 to destroy.` Only `azurerm_eventgrid_system_topic_event_subscription.dicom_created[0]` (`evgs-dicom-created-raw-imaging`) planned. |
| Phase 7 (Event Grid Apply) | 2026-11-27 15:49 | Executed approved `terraform -chdir=terraform apply "tfplan"` and verified live Event Grid subscription & output via Azure CLI | Passed | `Apply complete! Resources: 1 added, 0 changed, 0 destroyed.` `evgs-dicom-created-raw-imaging` `provisioningState: Succeeded` on `evgt-medimg-poc`, targeting `func-medimg-poc-dq0qhr/functions/DicomMetadataProcessor` (`Microsoft.Storage.BlobCreated`, `raw-imaging/*.dcm`); `eventgrid_subscription_enabled = true`. Synthetic DICOM upload & E2E verification await separate approval. |
| Phase 7 (Synthetic DICOM Fixture) | 2026-11-27 16:00 | Generated `test-fixtures/synthetic-ct-study-001.dcm` using `pydicom`; validated via `dcmread` and extracted metadata with `dicom_processor.py` | Passed | File 544 bytes, SHA-256 `4A2DE7BDA920FF4A60C266EDD82EA8250ABB4E38D3EE85BE2270A1EBC7FF8717`. Metadata extracted: `SopInstanceUID = 2.25.198765432109876543210987654321`, `Modality = CT`, `StudyDate = 20261127`, `PatientID = SYNTHETIC-PATIENT-001`. All 6 unit tests pass. File added to `.gitignore` as `test-fixtures/` and `*.dcm`. |
| Phase 7 (Temp Access + Upload) | 2026-11-27 16:02 | Added temporary container-scoped `Storage Blob Data Contributor` RBAC and `/32` firewall allowlist; uploaded synthetic DICOM to `raw-imaging/`; ran idempotency test (upload 2) | Passed (Uploaded) | Signed-in principal `2817befc-52c4-46c4-b17e-937ca8b48550` confirmed. Temp RBAC `d54ddee6-d3ae-42fc-b578-a0be4a36458c` (container scope, `--auth-mode login` only). Upload 1 ETag `0x8DF4C71B17C7AE8` at `10:32:10Z`. Upload 2 ETag `0x8DF4C720599B994` at `10:34:31Z`. |
| Phase 7 (E2E Verification) | 2026-11-27 16:10 | Verified blob metadata, Event Grid metrics, Function execution metrics, and Cosmos DB DocumentCount | Passed (Full E2E PASS) | See Test 6.3 in testing.md for full evidence table. All 6 E2E checks passed. |
| Phase 7 (Rollback) | 2026-11-27 22:17 | Removed temp firewall IP `106.219.209.62/32`, deleted temp RBAC assignment `d54ddee6-...`, verified storage firewall restored | Passed | `defaultAction: Deny`, `ipRules: []`, VNet rule `snet-medimg-poc-func` present. RBAC scope query returns `[]`. |
| Phase 7 (Terraform No-Op) | 2026-11-27 22:19 | Ran `terraform -chdir=terraform plan -no-color` post-rollback | Passed | `No changes. Your infrastructure matches the configuration.` All 29 resources match state. |

---

## Phase 6 Deployed Infrastructure (Verified Live)

- **User-Assigned Managed Identity (`id-medimg-poc-func`):** Client ID `2b0ab27c-587b-4510-a73a-ee03de3a2c3f`, Principal ID `1dded4c7-81e9-4729-a0ac-39e9bb042ad5`.
- **RBAC Assignments Verified:**
  - `stmedimgpocimgixxbu9`: `Storage Blob Data Contributor`
  - `stmedimgpocfndq0qhr`: `Storage Blob Data Owner`, `Storage Queue Data Contributor`, `Storage Table Data Contributor`
  - `cosmos-medimg-poc-x7lz4j`: `Cosmos DB Built-in Data Contributor` (`00000000-0000-0000-0000-000000000002`)
- **Dedicated Function Host Storage (`stmedimgpocfndq0qhr`):** `Standard_LRS`, `HNS: false`, `AllowSharedKey: true`, `DefaultOAuth: true`, `NetworkDefault: Deny`, `IpRules: []`, VNet rule `snet-medimg-poc-func`, private `deployments` container (`PublicAccess: None`).
- **Cosmos DB Serverless (`cosmos-medimg-poc-x7lz4j`):** `EnableServerless`, `DisableLocalAuth: true`, `VnetFilter: true`, `MedicalImagingDB` / `DicomMetadata` (`/StudyInstanceUID`, v2).
- **Flex Consumption Function App (`func-medimg-poc-dq0qhr`):** `State: Running`, `HttpsOnly: true`, `python 3.11`, `VnetSubnet: snet-medimg-poc-func`, `DeploymentStorage: UserAssignedIdentity`, `AzureWebJobsStorage__credential = managedidentity` (with `AccountKey=` empty).
- **VNet & Subnet (`vnet-medimg-poc` / `snet-medimg-poc-func`):** `10.20.1.0/24`, delegated to `Microsoft.App/environments`, service endpoints `Microsoft.AzureCosmosDB` & `Microsoft.Storage`.
- **Event Grid System Topic (`evgt-medimg-poc`):** `Succeeded` on `stmedimgpocimgixxbu9`; subscriptions `[]` (disabled pending code publish).

---

## Phase 5 Deployed Additions (Verified Live — Control Plane)

- **New Container (`PublicAccess: None`):** `worm-poc` (total 7 private containers on `stmedimgpocimgixxbu9`).
- **Time-Based WORM Policies (`immutabilityPolicies/default`):**
  - `worm-poc`: `RetentionDays = 2555`, `State = "Unlocked"`, `ProtectedAppendWrites = false`.
  - `compliance-hold`: `RetentionDays = 2555`, `State = "Unlocked"`, `ProtectedAppendWrites = false`.
- **Container Legal Hold (`compliance-hold`):** `hasLegalHold = true`, tag `case2026poc` (Azure normalizes Legal Hold tags to lowercase).
- **Untouched Production/Demo Containers:** `raw-imaging`, `hot-archive`, `cold-archive`, `rehydration-test`, `archive-demo` remain `HasImmutabilityPolicy = False`, `HasLegalHold = False`.

---

## Phase 4 Deployed Additions (Verified Live)

- **New Containers (`PublicAccess: None`):** `hot-archive`, `cold-archive`, `archive-demo` (total 6 private containers on `stmedimgpocimgixxbu9`).
- **Lifecycle Management Policy (`managementPolicies/default`):**
  - `medical-imaging-production-lifecycle`: `raw-imaging/`, `hot-archive/`, `cold-archive/` (`blockBlob`) → `tierToCool` `180d`, `tierToCold` `540d`, `delete` `2555d`, `tierToArchive: null`.
  - `compliance-hold-tiering-no-delete`: `compliance-hold/` (`blockBlob`) → `tierToCool` `180d`, `tierToCold` `540d`, `delete: null`, `tierToArchive: null`.
  - `archive-demo/` and `rehydration-test/` excluded from all lifecycle rules.

---

## Phase 3 Deployed Resource Inventory (Verified Live)

| # | Terraform Address | Deployed Azure Resource | Verified Key Properties |
|---|---|---|---|
| 1 | `module.storage.random_string.storage_suffix` | `ixxbu9` | 6-char lowercase alphanumeric suffix |
| 2 | `module.resource_group.azurerm_resource_group.this` | `rg-medimg-poc-centralindia` | Location: `centralindia`, State: `Succeeded` |
| 3 | `module.storage.azurerm_storage_account.imaging` | `stmedimgpocimgixxbu9` | Kind: `StorageV2`, SKU: `Standard_RAGRS`, `isHnsEnabled: true`, `AccessTier: Hot`, `HttpsOnly: true`, `MinTLS: TLS1_2`, `AllowPublicBlob: false`, `DefaultOAuth: true`, `IdentityType: SystemAssigned`, `PrimaryLoc: centralindia` (`available`), `SecondaryLoc: southindia` (`available`), Firewall: `defaultAction: Deny`, `ipRules: []`, `bypass: Logging, Metrics, AzureServices` |
| 4 | `module.storage.azurerm_storage_container.containers["raw-imaging"]` | `raw-imaging` | `publicAccess: None` |
| 5 | `module.storage.azurerm_storage_container.containers["compliance-hold"]` | `compliance-hold` | `publicAccess: None` |
| 6 | `module.storage.azurerm_storage_container.containers["rehydration-test"]` | `rehydration-test` | `publicAccess: None` |

**Verified Endpoints:**
- Primary Blob: `https://stmedimgpocimgixxbu9.blob.core.windows.net/`
- Primary DFS (ADLS Gen2): `https://stmedimgpocimgixxbu9.dfs.core.windows.net/`
- Secondary Blob (RA-GRS): `https://stmedimgpocimgixxbu9-secondary.blob.core.windows.net/`
- Secondary DFS (RA-GRS): `https://stmedimgpocimgixxbu9-secondary.dfs.core.windows.net/`

## Phase 3 Network Security, Cost Assumptions & Limitations

- **Network Security:** `networkRuleSet.defaultAction = "Deny"`, `ipRules = []`, `allowBlobPublicAccess = false`, `bypass = "Logging, Metrics, AzureServices"`. External workstation data-plane uploads remain blocked until an approved IP/CIDR or authorized VNet/Private Endpoint path is configured.
- **Estimated Cost (POC Assumptions, Not Billing Quotes):** ~$0.05 – $0.20/month for Phase 3 Storage (`Standard_RAGRS`, empty / < 1 GB synthetic test files, minimal transactions); $0.00 for Resource Group and private containers; monitoring costs (~$0.50 – $2.30/month) apply only when Phase 10 is deployed.
- **Known Limitations:** `shared_access_key_enabled = true` and `public_network_access_enabled = true` (needed for IP firewall evaluation without Private Endpoints) are active in Phase 3; WORM policies (`hasImmutabilityPolicy: False`) and Lifecycle Management rules are scheduled for Phases 4 and 5.
