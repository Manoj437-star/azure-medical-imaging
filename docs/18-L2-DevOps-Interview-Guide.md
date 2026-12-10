# 18 – L2 DevOps Interview Guide

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale
**Date:** 2026-11-27
**Purpose:** Interview preparation for L2 DevOps Engineer role — based entirely on this POC
**Index:** [← docs/README.md](README.md)

---

> [!NOTE]
> All answers are grounded in the actual implementation of this POC. Architecture decisions, Terraform code, CLI outputs, and E2E test results are real. Use these as a basis for discussion, not memorisation.

---

## Table of Contents

1. [Architecture Questions](#1-architecture-questions)
2. [Security Questions](#2-security-questions)
3. [Terraform Questions](#3-terraform-questions)
4. [Event Grid Questions](#4-event-grid-questions)
5. [DICOM Processing Questions](#5-dicom-processing-questions)
6. [Operations Questions](#6-operations-questions)
7. [Quick Reference Commands](#7-quick-reference-commands)

---

## 1. Architecture Questions

---

**Q: Why did you choose Azure Data Lake Storage Gen2 (ADLS Gen2) instead of a standard Blob Storage account?**

A: Medical imaging at scale requires hierarchical namespace (HNS) for three reasons:
1. **Performance at scale** — HNS enables true directory operations (rename, move) in O(1) time, critical when organising DICOM studies into study/series/instance hierarchies.
2. **ACL-level access control** — ADLS Gen2 supports POSIX-style ACLs at the directory level, enabling fine-grained access per department or study.
3. **Lifecycle management compatibility** — The POC uses blob lifecycle management with ADLS Gen2 (HNS=true), noting the specific constraint that version-level WORM is not supported on HNS — container-level WORM is used instead.

The tradeoff: HNS prevents customer-initiated account failover in some regions. This is a known DR gap documented in [15-Disaster-Recovery.md](15-Disaster-Recovery.md).

---

**Q: Why use container-level WORM instead of version-level WORM?**

A: Azure ADLS Gen2 (`isHnsEnabled = true`) does not support version-level immutability. This is an Azure platform constraint. Container-level WORM (time-based retention policy) is the only supported immutability mechanism for HNS-enabled accounts. The POC uses 2555-day (7-year) container-level WORM on `worm-poc` and `compliance-hold`, matching typical medical imaging regulatory retention requirements (HIPAA minimum 6 years, some jurisdictions require 7+).

---

**Q: Why use the Cool tier after 90 days rather than immediately archiving?**

A: DICOM studies are frequently accessed in the 30–90 day window post-acquisition for radiology review, oncology follow-up, and referral. After 90 days, access frequency drops sharply. The lifecycle progression (Hot → Cool 90d → Cold 365d → Archive 730d) matches actual clinical access patterns:
- **Hot (0–90d):** Active clinical use
- **Cool (91–365d):** Occasional review, secondary reads
- **Cold (366–730d):** Rare historical access
- **Archive (731d+):** Compliance retention only

Archive rehydration takes hours; that delay is acceptable for compliance-only access but not for active clinical review.

---

**Q: Why choose Flex Consumption (FC1) over Y1 Consumption or Premium EP1?**

A: 

| Plan | Reason not chosen |
|---|---|
| **Y1 Consumption** | Does not support VNet integration — cannot reach storage account or Cosmos DB in the private VNet |
| **Premium EP1** | Always-on, minimum ~\$140/mo; overkill for POC with < 100 executions/day |
| **FC1 Flex Consumption** | ✅ VNet integration supported; scales to zero (no idle cost); pay-per-execution after free grant |

For production at scale, Premium EP1 or Dedicated may be appropriate if consistent low-latency is required (Flex Consumption has cold-start for infrequent workloads).

---

**Q: Why choose Cosmos DB Serverless instead of Provisioned Throughput?**

A: POC-stage workload. Expected operations: < 100/day. Serverless billing is per-operation, with zero idle cost. The break-even point between Serverless and minimum Provisioned (400 RU/s) is approximately 1.4 million RUs per month. At POC volume, Serverless costs < \$1.25/month vs ~\$23/month for minimum Provisioned.

**Production consideration:** Serverless does not support geo-replication. For production, switch to Provisioned Throughput with autoscale and add a second `geo_location` block in Terraform.

---

**Q: Why use `/StudyInstanceUID` as the Cosmos DB partition key?**

A: Three reasons:
1. **High cardinality** — Every DICOM study has a globally unique UID (UUID-like, e.g., `1.2.840.10008.5.1.4.1.1.2.xxx`). This distributes evenly across partitions with no hot-partition risk.
2. **Query alignment** — The most common clinical query is "retrieve all series and images for study X." With `StudyInstanceUID` as the partition key, this query executes within a single partition (O(1) RU cost), never requiring cross-partition fan-out.
3. **DICOM standard compliance** — `StudyInstanceUID` (tag 0020,000D) is a Type 1 mandatory attribute in all DICOM SOP classes. It is always present in a valid DICOM file. Using a mandatory, unique, high-cardinality tag as a partition key is reliable.

---

## 2. Security Questions

---

**Q: How does the Azure Function authenticate to Storage and Cosmos DB without credentials in code?**

A: The Function App is assigned a **User-Assigned Managed Identity (UAMI)** named `id-medimg-poc-func`. At runtime, the Function SDK's `DefaultAzureCredential` automatically obtains an Entra ID token from the managed identity endpoint (IMDS at `169.254.169.254`). No secrets, connection strings, or SAS tokens are present in code or app settings.

The UAMI has two RBAC assignments:
1. `Storage Blob Data Reader` on `stmedimgpocimgixxbu9` — allows reading DICOM blobs
2. `Cosmos DB Built-in Data Contributor` (00000000-0000-0000-0000-000000000002) on the Cosmos account — allows reading and writing metadata documents

---

**Q: What RBAC roles were chosen and why those specific roles?**

A: Principle of least privilege:

| Role | On | Why not a broader role |
|---|---|---|
| `Storage Blob Data Reader` | Imaging SA | Function only reads blobs, never writes them (metadata written separately via `set_blob_metadata` which requires `Storage Blob Data Contributor`) |
| `Storage Blob Data Contributor` | raw-imaging container (temporary, E2E test only) | Granted to operator workstation at container scope only, not account scope; removed immediately after test |
| `Cosmos DB Built-in Data Contributor` | Cosmos account | Grants data-plane CRUD; does not grant management-plane access (cannot modify account config) |

Using `Owner` or `Contributor` would violate least privilege and expose unnecessary blast radius.

---

**Q: How is the VNet used for isolation if Private Endpoints are not deployed?**

A: Service Endpoints are configured on `snet-medimg-poc-func` for `Microsoft.Storage` and `Microsoft.AzureCosmosDB`. Service Endpoints route traffic from the subnet directly to the Azure backbone without traversing the public internet, but they do not allocate a private IP for the resource. The resource still has a public endpoint — it is just restricted by network rules to allow only traffic from the named subnet.

**Key difference from Private Endpoints:**
- Service Endpoint: traffic routes via backbone, but source IP is the VNet subnet IP. The storage account's public endpoint still exists.
- Private Endpoint: resource gets a private IP in your VNet. Public endpoint can be disabled entirely.

For production with PHI, Private Endpoints are required (P0 gap in [17-Production-Readiness-Gaps.md](17-Production-Readiness-Gaps.md)).

---

**Q: What was TS-007 and why did it happen?**

A: When a Flex Consumption Function App is created with identity-based storage connections (no account key), ARM automatically injects an `AzureWebJobsStorage` app setting during deployment with the value `AccountKey=` (empty key). This overwrites the correct Managed Identity-based connection string.

**Root cause:** ARM applies a post-deployment fixup that assumes key-based storage connections. This is a known Flex Consumption behaviour when `shared_access_key_enabled = false` on the host storage account.

**Fix:**
1. Delete the bad app setting: `az functionapp config appsettings delete --settings AzureWebJobsStorage`
2. Add `ignore_changes = [app_settings["AzureWebJobsStorage"]]` to the Terraform `lifecycle` block to prevent Terraform from reverting the fix on subsequent applies.

---

## 3. Terraform Questions

---

**Q: Why set `resource_provider_registrations = "none"` in providers.tf?**

A: By default, the Terraform `azurerm` provider attempts to register all Azure resource providers on every `terraform plan`. In an enterprise environment where the user may lack permissions to register providers, or where provider registration is managed separately, this causes 60-second hangs and potential failures. Setting `resource_provider_registrations = "none"` tells Terraform to assume all required providers are already registered. The 8 required providers are registered manually as a prerequisite (see [12-Deployment-Runbook.md](12-Deployment-Runbook.md) §1).

---

**Q: Why is the Event Grid subscription deployed in two steps?**

A: Azure Resource Manager performs a **validation handshake** when creating an Event Grid subscription with a Function endpoint. ARM sends a POST request to the function URL to confirm the endpoint is live and returns HTTP 200. If the function code is not yet deployed, the endpoint returns 404 and the subscription creation fails.

The two-step pattern solves this:
1. `enable_eventgrid_function_subscription = false` → Terraform creates all infrastructure except the subscription. Function code is then deployed.
2. `enable_eventgrid_function_subscription = true` → Terraform creates the subscription. The validation handshake succeeds because the function endpoint is live.

The guard is implemented with a `count = var.enable_eventgrid_function_subscription ? 1 : 0` on the subscription resource.

---

**Q: Why is `ignore_changes` used in the Function App lifecycle block?**

A: To prevent Terraform from overwriting app settings that are managed by ARM (not by Terraform). Specifically:
- `AzureWebJobsStorage` — ARM injects this after deployment (TS-007)
- `tags` — Azure may add system tags that Terraform would otherwise delete on the next apply

Without `ignore_changes`, every `terraform apply` would revert the ARM-injected setting, breaking the function.

---

**Q: Why use a `random_string` suffix for resource names?**

A: Several Azure resources require globally unique names (storage accounts, Cosmos DB accounts, Function Apps). Hardcoding names risks conflicts with existing resources in other subscriptions. `random_string` generates a deterministic suffix (stored in Terraform state) that remains stable across applies but is unique across the global namespace. Example: `cosmos-medimg-poc-${random_string.suffix.result}` → `cosmos-medimg-poc-x7lz4j`.

---

**Q: What are the risks of using local Terraform state?**

A: Local state (`terraform.tfstate` on disk) has three risks:
1. **State loss** — If the file is deleted or the disk fails, Terraform loses its mapping of configuration to Azure resources. Recovery requires re-importing all resources manually.
2. **State corruption** — An interrupted apply can leave a partially written state file, causing subsequent plans to fail or produce incorrect diffs.
3. **No concurrency control** — Multiple engineers can run `terraform apply` simultaneously, causing race conditions and conflicting state.

**Production fix:** Use the `azurerm` remote backend with Azure Storage + state locking (Blob lease). This stores state in a versioned blob and prevents concurrent applies.

---

## 4. Event Grid Questions

---

**Q: What event types does this subscription receive and why only BlobCreated?**

A: The subscription filters to `Microsoft.Storage.BlobCreated` only. This is the only event that indicates a new DICOM file has arrived for processing. Other storage events (BlobDeleted, BlobMetadataUpdated, BlobTierChanged) would not benefit from DICOM processing and would generate unnecessary function invocations. Filtering to `BlobCreated` minimises cost and reduces the risk of processing incorrect events.

---

**Q: Why do you need both `subject_begins_with` AND `subject_ends_with` filters?**

A: 

| Filter | Without it | With it |
|---|---|---|
| `begins_with=/blobServices/default/containers/raw-imaging/` | Function would trigger on blobs in ALL 7 containers | Restricts to raw-imaging only |
| `ends_with=.dcm` | Function would trigger on ALL file types in raw-imaging (config files, manifests, etc.) | Restricts to DICOM files only |

Both filters are AND conditions. Only events matching both pass to the function.

---

**Q: Why set `max_events_per_batch = 1`?**

A: To ensure each function invocation processes exactly one DICOM file. With batch size > 1:
- If the function fails mid-batch, Event Grid redelivers the entire batch, potentially reprocessing successful items
- Idempotency logic becomes more complex (must track state per item in the batch)
- A single large DICOM file could cause a timeout, failing the entire batch

With `max_events_per_batch = 1`, each invocation is atomic and independently retriable.

---

**Q: Why is `PublishSuccessCount (4) > MatchedEventCount (2)` in the E2E test metrics?**

A: Azure Storage emits multiple internal events per upload operation. For a `PutBlob` operation (simple upload), Azure emits events at different stages (block put, block list commit, metadata update, etc.). All of these generate `BlobCreated` events at the System Topic level. However, only 2 of the 4 published events matched the subject filters (the 2 actual `.dcm` file uploads to `raw-imaging`). The other 2 were either non-matching events (wrong container, wrong extension, or internal storage operations) that were correctly discarded by the subscription filter.

---

## 5. DICOM Processing Questions

---

**Q: Why use `stop_before_pixels = True` when reading DICOM files with pydicom?**

A: Medical DICOM files typically consist of a small metadata header followed by large pixel arrays (image data). A CT study SOPInstance can easily be 100–500 MB of pixel data. Setting `stop_before_pixels = True` tells pydicom to stop parsing the file before it reaches the pixel data array. The result:
- **Performance** — Reading only the header takes milliseconds; reading full pixel data can take seconds and require hundreds of MB of memory
- **Cost** — Less data transfer from blob storage; less memory consumption in the Function App
- **Purpose alignment** — The function only extracts metadata (patient ID, modality, UIDs, dates) — it does not process pixel values. Reading pixel data would be pure waste.

---

**Q: Explain the two-layer idempotency design.**

A: Event Grid guarantees **at-least-once delivery**, not exactly-once. The function must handle duplicate events without side effects:

**Layer 1 — ETag comparison (before any processing):**
```python
stored_etag = blob_metadata.get("dicom_processed_etag", "")
current_etag = event_data.get("eTag", "")
if stored_etag == current_etag:
    return "already_processed"  # skip — same blob, already done
```
This handles Event Grid redelivery of the same event for the same blob version. Cost: 1 blob metadata read.

**Layer 2 — Cosmos upsert with conflict handling (after processing):**
```python
try:
    container.upsert_item(document)
except CosmosResourceExistsError:
    container.replace_item(document["id"], document)
```
This handles the case where Layer 1 is bypassed (re-upload of the same path with a different ETag). The document is updated, not duplicated. DocumentCount stays at 1.

The E2E test confirmed both layers: Upload 2 set a new ETag, bypassing Layer 1, triggering Layer 2 with `duplicate_updated` and `DocumentCount` remaining at 1.

---

**Q: Why is `PatientID` stored in Cosmos DB but never logged?**

A: `PatientID` is Protected Health Information (PHI) under HIPAA. Including it in function logs would create uncontrolled PHI exposure in log streams, monitoring dashboards, and potentially alert notifications. The function:
- Stores `PatientID` in Cosmos DB (a controlled data store with Entra ID auth and VNet isolation)
- Never includes `PatientID` in `logging.info()`, `logging.error()`, or any log output
- Never includes it in exception messages or HTTP response bodies

This is a code-level PHI protection measure, not just a configuration one. PHI handling policy must be reviewed by a compliance officer before connecting real patient data.

---

## 6. Operations Questions

---

**Q: How do you verify E2E processing success without direct Cosmos DB access from your workstation?**

A: The function writes blob metadata to the processed blob after successfully creating the Cosmos document. Specifically:
```json
{
  "dicom_processed": "true",
  "dicom_processed_etag": "<ETag>",
  "modality": "CT",
  "acquisition_date": "2026-11-27",
  "lifecycle_managed": "true"
}
```

If `dicom_processed=true` is present, the function reached the blob-metadata-write step, which only executes after a successful Cosmos upsert. This is definitive proof of end-to-end success without needing to query Cosmos directly. Additionally, Azure Monitor metrics confirm `OnDemandFunctionExecutionCount=2` and `DocumentCount: 0→1`, which is corroborating evidence.

---

**Q: What monitoring is available on Flex Consumption without Application Insights?**

A: Limited but sufficient for verification:

| Method | Available | What it shows |
|---|---|---|
| `az monitor metrics list` for Function | ✅ | `OnDemandFunctionExecutionCount`, error count |
| `az monitor metrics list` for Event Grid | ✅ | Publish, match, delivery, failure metrics (PT1M) |
| `az monitor metrics list` for Cosmos | ✅ | `DocumentCount`, `TotalRequests` (PT5M minimum) |
| `az storage blob metadata show` | ✅ | Blob-level processing proof |
| SCM log streaming (`az webapp log tail`) | ❌ | 404 on Flex Consumption — not supported |
| Application Insights traces | ❌ | Not deployed in this POC |

For production, Application Insights is P0 (see [17-Production-Readiness-Gaps.md](17-Production-Readiness-Gaps.md)). It provides function-level structured logging, distributed tracing, and live metrics.

---

**Q: Walk me through the rollback procedure after the E2E test.**

A: Two changes were made temporarily: a firewall IP rule and a container-scoped RBAC assignment. Both are reverted in this order:

1. **Remove IP rule:**
   ```bash
   az storage account network-rule remove \
     --account-name stmedimgpocimgixxbu9 \
     --ip-address "106.219.209.62"
   ```

2. **Remove RBAC assignment:**
   ```bash
   az role assignment delete \
     --assignee "2817befc-52c4-46c4-b17e-937ca8b48550" \
     --role "Storage Blob Data Contributor" \
     --scope ".../containers/raw-imaging"
   ```

3. **Verify restoration:**
   ```bash
   az storage account show -n stmedimgpocimgixxbu9 --query networkRuleSet
   # Expected: defaultAction=Deny, ipRules=[]
   
   az role assignment list --assignee "2817befc..." --scope ".../raw-imaging"
   # Expected: empty
   
   cd terraform && terraform plan -no-color
   # Expected: No changes.
   ```

All three verifications passed in the Phase 7 rollback (2026-11-27).

---

## 7. Quick Reference Commands

### Terraform plan and apply

```bash
cd terraform

# Plan (always review before apply)
terraform plan -out=tfplan

# Apply saved plan only
terraform apply "tfplan"

# Check for drift (read-only)
terraform plan -no-color
```

### Function code deployment

```powershell
cd functions
python -m venv .venv
.venv\Scripts\python.exe -m pip install -r requirements.txt
Compress-Archive -Path . -DestinationPath deploy_package.zip -Force
cd ..

az functionapp deployment source config-zip `
  -g rg-medimg-poc-centralindia `
  -n func-medimg-poc-dq0qhr `
  --src functions/deploy_package.zip `
  --build-remote true `
  --timeout 300
```

### Verify function host status and registered functions

```bash
az functionapp show \
  -n func-medimg-poc-dq0qhr \
  -g rg-medimg-poc-centralindia \
  --query "{state:state, hostName:defaultHostName}"

az functionapp function list \
  -n func-medimg-poc-dq0qhr \
  -g rg-medimg-poc-centralindia \
  --query "[].name"
```

### Run unit tests

```powershell
$env:PYTHONPATH = "functions"
functions\.venv\Scripts\python.exe -m unittest discover -s functions -p "test_*.py" -v
```

### Verify Event Grid delivery metrics

```bash
az monitor metrics list \
  --resource /subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.EventGrid/systemTopics/evgt-medimg-poc \
  --metric PublishSuccessCount MatchedEventCount DeliverySuccessCount DeliveryAttemptFailCount \
  --interval PT1M \
  --output table
```

### Verify blob processing metadata

```bash
az storage blob metadata show \
  --account-name stmedimgpocimgixxbu9 \
  --container-name raw-imaging \
  --name synthetic-ct-study-001.dcm \
  --auth-mode login
```

### Verify storage firewall is restored

```bash
az storage account show \
  -n stmedimgpocimgixxbu9 \
  -g rg-medimg-poc-centralindia \
  --query "{defaultAction:networkRuleSet.defaultAction, ipRules:networkRuleSet.ipRules}"
```

---

*All Q&A answers based on verified implementation. No theoretical answers — every claim maps to actual Terraform code, CLI outputs, or E2E test evidence from this POC.*
