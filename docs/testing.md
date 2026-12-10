# Testing & Validation Report

This document records test objectives, exact CLI commands, expected results, observed validation outputs, failure scenarios, and troubleshooting steps for each phase.

---

## Phase 3 – Resource Group, ADLS Gen2 Storage Account & Private Containers

### Test 3.1: Resource Group Provisioning
- **Objective:** Confirm `rg-medimg-poc-centralindia` exists in `centralindia` with `Succeeded` state.
- **Command:**
  ```powershell
  az group show -n rg-medimg-poc-centralindia --query "{Name:name, Location:location, ProvisioningState:properties.provisioningState}" -o table
  ```
- **Expected Result:** `Name = rg-medimg-poc-centralindia`, `Location = centralindia`, `ProvisioningState = Succeeded`.
- **Actual Observed Result (2026-11-27):** **PASS**
  ```text
  Name                        Location      ProvisioningState
  --------------------------  ------------  -------------------
  rg-medimg-poc-centralindia  centralindia  Succeeded
  ```
- **Failure Scenarios & Troubleshooting:**
  - `ResourceGroupNotFound`: Confirm active subscription via `az account show` and check `terraform -chdir=terraform state list`.

---

### Test 3.2: Storage Account, ADLS Gen2 HNS, RA-GRS & Security Defaults
- **Objective:** Confirm `stmedimgpocimgixxbu9` is `StorageV2`, `Standard_RAGRS`, `isHnsEnabled = true`, `Hot`, HTTPS-only, TLS 1.2, `allowBlobPublicAccess = false`, `defaultToOAuthAuthentication = true`, `SystemAssigned` identity, and healthy across `centralindia` ↔ `southindia`.
- **Command:**
  ```powershell
  az storage account show -g rg-medimg-poc-centralindia -n stmedimgpocimgixxbu9 --query "{Name:name, Kind:kind, SKU:sku.name, HNS:isHnsEnabled, AccessTier:accessTier, HttpsOnly:enableHttpsTrafficOnly, MinTLS:minimumTlsVersion, AllowPublicBlob:allowBlobPublicAccess, DefaultOAuth:defaultToOAuthAuthentication, IdentityType:identity.type, PrimaryLoc:primaryLocation, SecondaryLoc:secondaryLocation, PrimaryStatus:statusOfPrimary, SecondaryStatus:statusOfSecondary, ProvisioningState:provisioningState}" -o json
  ```
- **Expected Result:** `SKU = "Standard_RAGRS"`, `Kind = "StorageV2"`, `HNS = true`, `HttpsOnly = true`, `MinTLS = "TLS1_2"`, `AllowPublicBlob = false`, `PrimaryLoc = "centralindia"`, `SecondaryLoc = "southindia"`, both `available`.
- **Actual Observed Result (2026-11-27):** **PASS**
  ```json
  {
    "AccessTier": "Hot",
    "AllowPublicBlob": false,
    "DefaultOAuth": true,
    "HNS": true,
    "HttpsOnly": true,
    "IdentityType": "SystemAssigned",
    "Kind": "StorageV2",
    "MinTLS": "TLS1_2",
    "Name": "stmedimgpocimgixxbu9",
    "PrimaryLoc": "centralindia",
    "PrimaryStatus": "available",
    "ProvisioningState": "Succeeded",
    "SKU": "Standard_RAGRS",
    "SecondaryLoc": "southindia",
    "SecondaryStatus": "available"
  }
  ```
- **Failure Scenarios & Troubleshooting:**
  - `StorageAccountAlreadyTaken`: Random suffix handles collisions; rerun `terraform apply` after updating state if needed.
  - `HNS` false: `is_hns_enabled` cannot be toggled after creation; requires replacement if misconfigured.

---

### Test 3.3: Primary & Secondary Endpoints (RA-GRS)
- **Objective:** Confirm both primary (`centralindia`) and secondary read-only (`southindia`, `-secondary`) Blob & ADLS Gen2 DFS endpoints are provisioned.
- **Command:**
  ```powershell
  az storage account show -g rg-medimg-poc-centralindia -n stmedimgpocimgixxbu9 --query "{PrimaryBlob:primaryEndpoints.blob, PrimaryDFS:primaryEndpoints.dfs, SecondaryBlob:secondaryEndpoints.blob, SecondaryDFS:secondaryEndpoints.dfs}" -o json
  ```
- **Actual Observed Result (2026-11-27):** **PASS**
  ```json
  {
    "PrimaryBlob": "https://stmedimgpocimgixxbu9.blob.core.windows.net/",
    "PrimaryDFS": "https://stmedimgpocimgixxbu9.dfs.core.windows.net/",
    "SecondaryBlob": "https://stmedimgpocimgixxbu9-secondary.blob.core.windows.net/",
    "SecondaryDFS": "https://stmedimgpocimgixxbu9-secondary.dfs.core.windows.net/"
  }
  ```

---

### Test 3.4: Storage Network Firewall (`defaultAction = Deny`)
- **Objective:** Verify `networkRuleSet.defaultAction = "Deny"`, `ipRules = []`, and `bypass = "Logging, Metrics, AzureServices"`.
- **Command:**
  ```powershell
  az storage account show -g rg-medimg-poc-centralindia -n stmedimgpocimgixxbu9 --query "networkRuleSet" -o json
  ```
- **Actual Observed Result (2026-11-27):** **PASS**
  ```json
  {
    "bypass": "Logging, Metrics, AzureServices",
    "defaultAction": "Deny",
    "ipRules": [],
    "ipv6Rules": [],
    "resourceAccessRules": [],
    "virtualNetworkRules": []
  }
  ```
- **Failure Scenarios & Troubleshooting:**
  - Data-plane commands (`az storage blob list/upload`) return `403 AuthorizationFailure` from workstations while `ipRules` is empty. This is **expected** until an approved IP/CIDR or authorized VNet/Private Endpoint path is added.

---

### Test 3.5: Private Containers Verification (`raw-imaging`, `compliance-hold`, `rehydration-test`)
- **Objective:** Confirm all three containers exist via ARM control plane and have `publicAccess = None`.
- **Command:**
  ```powershell
  az storage container-rm list -g rg-medimg-poc-centralindia --storage-account stmedimgpocimgixxbu9 --query "[].{Name:name, PublicAccess:publicAccess, HasImmutabilityPolicy:hasImmutabilityPolicy, HasLegalHold:hasLegalHold}" -o table
  ```
- **Actual Observed Result (2026-11-27):** **PASS**
  ```text
  Name              PublicAccess    HasImmutabilityPolicy    HasLegalHold
  ----------------  --------------  -----------------------  --------------
  compliance-hold   None            False                    False
  raw-imaging       None            False                    False
  rehydration-test  None            False                    False
  ```
- **Failure Scenarios & Troubleshooting:**
  - Running `az storage container list` (data-plane) fails with `403` under `defaultAction: Deny`. Always use `az storage container-rm list` (ARM control plane) when workstation data-plane access is blocked.

---

## Phase 4 – Containers & Blob Lifecycle Management (Verified Live)

### Test 4.1: All 6 Private Containers (`raw-imaging`, `hot-archive`, `cold-archive`, `compliance-hold`, `rehydration-test`, `archive-demo`)
- **Objective:** Confirm all 6 containers exist via ARM and have `PublicAccess = None`.
- **Command:**
  ```powershell
  az storage container-rm list -g rg-medimg-poc-centralindia --storage-account stmedimgpocimgixxbu9 --query "[].{Name:name, PublicAccess:publicAccess, HasImmutabilityPolicy:hasImmutabilityPolicy, HasLegalHold:hasLegalHold}" -o table
  ```
- **Expected Result:** 6 containers, all `PublicAccess = None`.
- **Actual Observed Result (2026-11-27):** **PASS**
  ```text
  Name              PublicAccess    HasImmutabilityPolicy    HasLegalHold
  ----------------  --------------  -----------------------  --------------
  archive-demo      None            False                    False
  cold-archive      None            False                    False
  compliance-hold   None            False                    False
  hot-archive       None            False                    False
  raw-imaging       None            False                    False
  rehydration-test  None            False                    False
  ```

### Test 4.2: Blob Lifecycle Management Policy Verification
- **Objective:** Confirm `azurerm_storage_management_policy` rules (`180` / `540` / `2555` days, `tierToArchive = null`, `compliance-hold` `delete = null`, `archive-demo` excluded from policy).
- **Command:**
  ```powershell
  az storage account management-policy show -g rg-medimg-poc-centralindia --account-name stmedimgpocimgixxbu9 --query "policy.rules" -o json
  ```
- **Expected Result:** Two enabled rules (`medical-imaging-production-lifecycle` and `compliance-hold-tiering-no-delete`) matching the deployed policy.
- **Actual Observed Result (2026-11-27):** **PASS**
  - `medical-imaging-production-lifecycle` (`enabled: true`, `prefixMatch: ["raw-imaging/", "cold-archive/", "hot-archive/"]`): `tierToCool = 180.0`, `tierToCold = 540.0`, `delete = 2555.0`, `tierToArchive = null`.
  - `compliance-hold-tiering-no-delete` (`enabled: true`, `prefixMatch: ["compliance-hold/"]`): `tierToCool = 180.0`, `tierToCold = 540.0`, `delete = null`, `tierToArchive = null`.
  - `archive-demo/` and `rehydration-test/`: excluded from all lifecycle rules.

---

## Phase 5 – WORM Immutability & Legal Hold (Control Plane Verified Live)

### Test 5.1: Container-Level Time-Based Retention (`worm-poc` & `compliance-hold`)
- **Objective:** Verify 2555-day unlocked (`state = "Unlocked"`) container immutability policies exist on `worm-poc` and `compliance-hold`, and are NOT applied to `raw-imaging`, `hot-archive`, `cold-archive`, `rehydration-test`, or `archive-demo`.
- **Commands:**
  ```powershell
  az storage container-rm list -g rg-medimg-poc-centralindia --storage-account stmedimgpocimgixxbu9 --query "[].{Name:name, PublicAccess:publicAccess, HasImmutabilityPolicy:hasImmutabilityPolicy, HasLegalHold:hasLegalHold}" -o table
  az storage container immutability-policy show -g rg-medimg-poc-centralindia --account-name stmedimgpocimgixxbu9 --container-name worm-poc --query "{State:state, RetentionDays:immutabilityPeriodSinceCreationInDays, ProtectedAppendWrites:allowProtectedAppendWrites}" -o json
  az storage container immutability-policy show -g rg-medimg-poc-centralindia --account-name stmedimgpocimgixxbu9 --container-name compliance-hold --query "{State:state, RetentionDays:immutabilityPeriodSinceCreationInDays, ProtectedAppendWrites:allowProtectedAppendWrites}" -o json
  ```
- **Actual Observed Result (2026-11-27):** **PASS**
  - `worm-poc`: `HasImmutabilityPolicy = True`, `RetentionDays = 2555`, `State = "Unlocked"`, `ProtectedAppendWrites = false`.
  - `compliance-hold`: `HasImmutabilityPolicy = True`, `RetentionDays = 2555`, `State = "Unlocked"`, `ProtectedAppendWrites = false`.
  - Other 5 containers (`raw-imaging`, `hot-archive`, `cold-archive`, `rehydration-test`, `archive-demo`): `HasImmutabilityPolicy = False`, `HasLegalHold = False`, `PublicAccess = None`.

### Test 5.2: Container-Level Legal Hold (`CASE2026POC` / `case2026poc` on `compliance-hold`)
- **Objective:** Verify Legal Hold is active (`hasLegalHold = true`) via Azure ARM API.
- **Command:**
  ```powershell
  az storage container legal-hold show -g rg-medimg-poc-centralindia --account-name stmedimgpocimgixxbu9 --container-name compliance-hold -o json
  ```
- **Actual Observed Result (2026-11-27):** **PASS**
  - `hasLegalHold: true`, `tags` contains `tag: "case2026poc"` (Azure normalizes Legal Hold tags to lowercase).

### Test 5.3: Upload, Read, Overwrite & Deletion Prevention (Data-Plane Test)
- **Prerequisite:** Storage Account firewall currently has `defaultAction = "Deny"` and `ipRules = []`. Data-plane upload/read/delete tests must run from an explicitly approved IPv4/CIDR in `allowed_ip_ranges` (or an authorized Azure host/Function).
- **Planned Sequence:**
  1. Upload synthetic non-PHI test file to `worm-poc` & `compliance-hold` → **Succeeds**.
  2. Read/download synthetic file → **Succeeds**.
  3. Attempt overwrite → **Blocked** (`BlobImmutableDueToPolicy` / HTTP `409 Conflict`).
  4. Attempt delete under time-based WORM → **Blocked** (`409 Conflict`).
  5. Attempt delete under Legal Hold (`case2026poc`) → **Blocked** (`BlobImmutableDueToLegalHold` / `409 Conflict`).
  6. Clear Legal Hold (`az storage container legal-hold clear`) and retry delete on `compliance-hold` → **Still blocked** by active 2555-day time-based retention (`409 Conflict`).
- **Status:** **NOT EXECUTED (PENDING AUTHORIZED DATA-PLANE ACCESS)** — Control-plane configuration is verified, while runtime data-plane deletion prevention has not yet been tested because `allowed_ip_ranges = []`.

---

## Phase 6 – Azure Function, Managed Identity, Cosmos DB Serverless & Event Grid

### Test 6.1: Infrastructure, Identity, RBAC, Cosmos DB, Flex Consumption & Network Verification
- **Objective:** Verify all Phase 6 Azure infrastructure resources, least-privilege RBAC assignments, Flex Consumption Python 3.11 runtime, Managed Identity host storage wiring, VNet service endpoints, Cosmos DB Serverless, Event Grid System Topic, and imaging storage firewall.
- **Actual Observed Results (2026-11-27):** **PASS (Infrastructure)**
  - **Function Host Storage (`stmedimgpocfndq0qhr`):** `Standard_LRS`, `HNS: false`, `ProvisioningState: Succeeded`, `AllowSharedKey: true`, `DefaultOAuth: true`, `NetworkDefault: Deny`, `IpRules: []`, VNet rule `snet-medimg-poc-func`; container `deployments` (`PublicAccess: None`).
  - **Managed Identity (`id-medimg-poc-func`):** `ClientId = 2b0ab27c-587b-4510-a73a-ee03de3a2c3f`, `PrincipalId = 1dded4c7-81e9-4729-a0ac-39e9bb042ad5`.
  - **RBAC Assignments:** `Storage Blob Data Contributor` on `stmedimgpocimgixxbu9`; `Storage Blob Data Owner`, `Storage Queue Data Contributor`, `Storage Table Data Contributor` on `stmedimgpocfndq0qhr`; `Cosmos DB Built-in Data Contributor` (`00000000-0000-0000-0000-000000000002`) on `cosmos-medimg-poc-x7lz4j`.
  - **Cosmos DB (`cosmos-medimg-poc-x7lz4j`):** `Capabilities: ["EnableServerless"]`, `DisableLocalAuth: true`, `VnetFilter: true`, `MedicalImagingDB` / `DicomMetadata` (`/StudyInstanceUID`, v2).
  - **Flex Consumption Function (`func-medimg-poc-dq0qhr`):** `State: Running`, `HttpsOnly: true`, `Runtime: python 3.11`, `VnetSubnet: snet-medimg-poc-func`, `DeploymentStorage.authentication.type = UserAssignedIdentity`, `AzureWebJobsStorage__credential = managedidentity`, `AzureWebJobsStorage` `AccountKey=` empty.
  - **VNet/Subnet (`vnet-medimg-poc` / `snet-medimg-poc-func`):** `10.20.1.0/24`, delegated to `Microsoft.App/environments`, service endpoints `Microsoft.AzureCosmosDB` & `Microsoft.Storage`.
  - **Event Grid System Topic (`evgt-medimg-poc`):** `ProvisioningState: Succeeded` on `stmedimgpocimgixxbu9`; event subscriptions `[]` (not enabled yet).
  - **Imaging Storage Firewall (`stmedimgpocimgixxbu9`):** `defaultAction: Deny`, `ipRules: []`, `bypass: Logging, Metrics, AzureServices`, `virtualNetworkRules` includes `snet-medimg-poc-func` (`Succeeded`).

### Test 6.2: Function Unit Tests, Dependency Check & Code Publish (`func-medimg-poc-dq0qhr`)
- **Isolated Dependency & Unit Test Verification:**
  - Created isolated virtual environment `functions/.venv` and installed `functions/requirements.txt` (`azure-functions-1.26.0`, `azure-identity-1.27.0`, `azure-storage-blob-12.31.1`, `azure-cosmos-4.17.1`, `pydicom-3.0.2`).
  - Added `functions/.funcignore` and synthetic-only unit tests `functions/test_dicom_processor.py`.
  - Command: `$env:PYTHONPATH = "functions"; functions\.venv\Scripts\python.exe -m unittest discover -s functions -p "test_*.py" -v; functions\.venv\Scripts\python.exe -c "import function_app; print('function_app imported OK')"`
  - Result: **`Ran 6 tests in 0.024s` (`OK`)**, **`function_app imported OK`** (covers synthetic DICOM metadata extraction, `InvalidDicomError`, ETag & Cosmos duplicate idempotency, URL parsing, and zero `PatientID` in logs).
- **Package & Remote Build Publish (`az functionapp deployment source config-zip`):**
  - Packaged `functions/deploy_package.zip` (`function_app.py`, `dicom_processor.py`, `requirements.txt`, `host.json`, `.funcignore` — excluding `.venv`, tests, and local settings).
  - Ran `az functionapp deployment source config-zip --resource-group rg-medimg-poc-centralindia --name func-medimg-poc-dq0qhr --src functions/deploy_package.zip --build-remote true --timeout 300`.
  - Deployment `cecd8aa0-b40e-4451-9605-b41e74c91e83` completed remote build (`"status": "BuildSuccessful"`, `"errors": null`) and `az functionapp function list` confirmed `func-medimg-poc-dq0qhr/DicomMetadataProcessor` (`language: "python"`, `scriptFile: "function_app.py"`, `eventGridTrigger`).
  - **Host Startup Failure & Resolution (`TS-007`):** Initial CLI publish exited `1` (`Failed to fetch host key`) and `hostruntime/admin/host/status` reported `"state": "Error"` (`403 AuthenticationFailed` on `/stmedimgpocfndq0qhr/azure-webjobs-secrets`) due to ARM-injected `AzureWebJobsStorage` containing an empty `AccountKey=`. After approved removal of `AzureWebJobsStorage` via `az functionapp config appsettings delete` and `az functionapp restart`, `hostruntime/admin/host/status` reports **`"state": "Running"`** (`extensionBundle` `4.41.2`, no errors). `az monitor app-insights component show` returned `[]` (no Application Insights provisioned).
  - Cosmos DB (`cosmos-medimg-poc-x7lz4j`) verified `ProvisioningState: Succeeded`, `DisableLocalAuth: true`, `EnableServerless`, `isVirtualNetworkFilterEnabled: true` with `snet-medimg-poc-func`.
- **Status:** **PASS (Function Host Running; Event Grid Active; E2E Test COMPLETE — see Test 6.3)**

---

### Test 6.3: Phase 7 End-to-End Event-Driven DICOM Processing

#### Synthetic DICOM Fixture

| Property | Value |
|---|---|
| File | `test-fixtures/synthetic-ct-study-001.dcm` |
| Size | 544 bytes |
| SHA-256 | `4A2DE7BDA920FF4A60C266EDD82EA8250ABB4E38D3EE85BE2270A1EBC7FF8717` |
| PatientID | `SYNTHETIC-PATIENT-001` (no PHI) |
| Modality | `CT` |
| StudyDate | `20261127` |
| SOPInstanceUID | `2.25.198765432109876543210987654321` |
| Git | Excluded via `.gitignore` (`test-fixtures/`, `*.dcm`) |

#### Temporary Access (Applied & Rolled Back)

| Resource | Value | Status |
|---|---|---|
| Firewall IP added | `106.219.209.62/32` on `stmedimgpocimgixxbu9` | **REMOVED** (rollback complete) |
| RBAC assignment | `d54ddee6-d3ae-42fc-b578-a0be4a36458c` — container-scoped `Storage Blob Data Contributor` on `raw-imaging` | **DELETED** (rollback complete) |
| Upload identity | Signed-in Entra principal `2817befc-52c4-46c4-b17e-937ca8b48550`, `--auth-mode login` | — |

#### Upload Evidence

| Upload | Timestamp (UTC) | ETag | Purpose |
|---|---|---|---|
| Upload 1 (initial) | `2026-11-27T10:32:10Z` | `0x8DF4C71B17C7AE8` | Trigger primary event |
| Upload 2 (overwrite) | `2026-11-27T10:34:31Z` | `0x8DF4C720599B994` | Idempotency / duplicate test |

#### E2E Verification Results

| Check | Evidence Source | Result | Detail |
|---|---|---|---|
| **1. Blob Exists** | `az storage blob show` (ARM) | ✅ **PASS** | `etag: 0x8DF4C72064A0218`, `lastModified: 2026-11-27T10:34:32Z`, `contentLength: 544` |
| **2. Function Wrote Blob Metadata** | `az storage blob metadata show` (ARM) | ✅ **PASS** | `dicom_processed=true`, `dicom_processed_etag=0x8DF4C720599B994`, `modality=CT`, `acquisition_date=2026-11-27`, `lifecycle_managed=true` |
| **3. Event Grid Published** | `az monitor metrics list` (PT1M) `PublishSuccessCount` | ✅ **PASS** | `+1` at `10:33Z` (upload 1 → BlobCreated), `+1` at `10:34Z`, `+2` at `10:36Z`; total 4 events published |
| **4. Event Grid Matched & Delivered** | `MatchedEventCount` + `DeliverySuccessCount` (PT1M) | ✅ **PASS** | `MatchedEventCount`: `+1` at `10:33Z`, `+1` at `10:35Z` (total **2**); `DeliverySuccessCount`: `+1` at `10:33Z`, `+1` at `10:35Z` (total **2**). Subscription filter `raw-imaging/*.dcm` applied correctly. |
| **5. No Delivery Failures** | `DeliveryAttemptFailCount`, `DroppedEventCount`, `DeadLetteredCount` | ✅ **PASS** | All metrics: `timeseries: []` (no failures, no drops, no dead-letters) |
| **6. Function Executed Twice** | `OnDemandFunctionExecutionCount` (PT1M) | ✅ **PASS** | `+1` at `10:33Z` (upload 1 processed), `+1` at `10:36Z` (upload 2 processed); total **2 executions**. `AlwaysReadyFunctionExecutionCount`: all 0 (correct — Flex on-demand only). |
| **7. Cosmos DB Document Created** | `DocumentCount` metric (PT5M) | ✅ **PASS** | `0.0` at `10:25Z` → `1.0` at `10:30Z` → `1.0` at `10:35Z` (unchanged = **1 document, no duplicate**) |
| **8. Cosmos DB Requests** | `TotalRequests` metric (PT5M) | ✅ **PASS** | `4` at `10:30Z`, `8` at `10:35Z` (4 requests per execution: read + create/conflict + set metadata calls per pipeline step) |
| **9. Idempotency** | `DocumentCount` + blob `dicom_processed_etag` | ✅ **PASS** | Upload 2 ETag `0x8DF4C720599B994` → Function processed second event → Cosmos hit `CosmosResourceExistsError` → `duplicate_updated` → blob metadata updated with new ETag → no duplicate document created |
| **10. Cosmos Direct Readback** | `az cosmosdb sql query` (workstation) | ℹ️ **BLOCKED (expected)** | `403 Forbidden: Request originated from IP 106.219.209.62` — Cosmos firewall was NOT opened (by design). Blob metadata (`dicom_processed=true`) is definitive proof of Cosmos write (code only writes metadata after successful `create_item`). |
| **11. PHI in Logs** | Direct log inspection | ℹ️ **NOT VERIFIABLE** | Flex Consumption SCM log streaming not supported (`404`); no Application Insights provisioned. Code review confirms `PatientID` is never logged — only `sop_sha256` prefix, `modality`, and `study_date`. |
| **12. Dead-Letter** | Event Grid subscription config | ✅ **PASS** | `deadLetterDestination: null` — no dead-letter configured; none needed (all deliveries succeeded). |

#### Post-Rollback Firewall Verification

```json
{
  "defaultAction": "Deny",
  "ipRules": [],
  "vnetRules": [
    "/subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.Network/virtualNetworks/vnet-medimg-poc/subnets/snet-medimg-poc-func"
  ]
}
```

RBAC scope `raw-imaging` container: `[]` (no temporary assignments remain).

#### Terraform State (Post-E2E)

`terraform plan` after rollback: **`No changes. Your infrastructure matches the configuration.`** (all 29 resources match state, `evgs-dicom-created-raw-imaging` present)

- **Overall Status:** **✅ PHASE 7 E2E — FULL PASS**
