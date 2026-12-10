# 11 – Cosmos DB Metadata Catalogue

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale
**Date:** 2026-11-27
**Status:** ✅ Fully deployed and verified (Phase 7 E2E passed)
**Index:** [← docs/README.md](README.md)

---

## Table of Contents

1. [Overview](#1-overview)
2. [Cosmos DB Account Configuration](#2-cosmos-db-account-configuration)
3. [Database and Container Design](#3-database-and-container-design)
4. [Partition Key Strategy](#4-partition-key-strategy)
5. [Authentication and Authorization](#5-authentication-and-authorization)
6. [Document Schema](#6-document-schema)
7. [Idempotency Design](#7-idempotency-design)
8. [Network Isolation](#8-network-isolation)
9. [Performance and Capacity Model](#9-performance-and-capacity-model)
10. [E2E Verified Metrics](#10-e2e-verified-metrics)
11. [Query Patterns](#11-query-patterns)
12. [Terraform Configuration](#12-terraform-configuration)
13. [Production Gaps](#13-production-gaps)

---

## 1. Overview

Azure Cosmos DB (NoSQL API) stores DICOM metadata documents extracted by the `DicomMetadataProcessor` function. Each ingested `.dcm` file produces one metadata document cataloguing UIDs, patient demographics (synthetic only in this POC), modality, study dates, and lifecycle status.

The catalogue enables downstream query patterns: retrieve all series for a study, filter by modality and date, or enumerate all DICOM files in a specific lifecycle state — without reading blob storage directly.

---

## 2. Cosmos DB Account Configuration

| Property | Value |
|---|---|
| **Account name** | `cosmos-medimg-poc-x7lz4j` |
| **API** | NoSQL (Core SQL) |
| **Capacity mode** | Serverless |
| **Consistency level** | Session |
| **Resource Group** | `rg-medimg-poc-centralindia` |
| **Region** | `centralindia` (single region) |
| **local_authentication_enabled** | `false` (Entra ID only — key-based auth disabled) |
| **is_virtual_network_filter_enabled** | `true` |
| **Allowed subnet** | `snet-medimg-poc-func` only |
| **Public network access** | Allowed from selected VNet subnet (not from public internet) |
| **Geo-replication** | ❌ Not configured (single region POC) |

---

## 3. Database and Container Design

| Level | Name | Notes |
|---|---|---|
| **Database** | `MedicalImagingDB` | NoSQL database resource |
| **Container** | `DicomMetadata` | Stores DICOM metadata documents |
| **Partition key** | `/StudyInstanceUID` | v2 partition key scheme |
| **Indexing policy** | Default (all paths indexed) | Not customised in POC |
| **TTL** | ❌ Not configured | Documents persist indefinitely |
| **Unique key policy** | ❌ Not configured | Idempotency enforced by application layer |

---

## 4. Partition Key Strategy

### Why `/StudyInstanceUID`?

The `StudyInstanceUID` is the DICOM standard's globally unique identifier for a single imaging study. A single study may contain multiple series (e.g., axial, coronal, sagittal) and each series contains multiple SOP instances (individual images). Using `StudyInstanceUID` as the partition key:

| Property | Benefit |
|---|---|
| **Study-level grouping** | All series and SOPs of one study land in the same logical partition — efficient study-level queries without fan-out |
| **High cardinality** | Each DICOM study has a globally unique UID (UUID-like) — good distribution, no hot-partition risk |
| **Query pattern alignment** | The most common clinical query is "give me all images for study X" — answered within a single partition (O(1) RU cost) |
| **Standard compliance** | StudyInstanceUID is a mandatory DICOM attribute (Type 1) — always present in valid DICOM files |

### Hierarchy for reference

```
StudyInstanceUID (partition)
  └── SeriesInstanceUID
        └── SOPInstanceUID (individual image — one Cosmos document per upload)
```

> [!NOTE]
> This POC creates one Cosmos document per `.dcm` upload. In production, a `.dcm` file typically represents one SOP instance. A full DICOM study may generate hundreds or thousands of documents in the same partition.

---

## 5. Authentication and Authorization

### Key-based auth disabled

```hcl
local_authentication_enabled = false
```

This setting disables Cosmos DB primary/secondary keys and resource tokens. All data-plane access must use Entra ID tokens. This prevents credential leakage through connection strings.

### RBAC Assignment

| Principal | Role | Scope |
|---|---|---|
| `id-medimg-poc-func` UAMI | **Cosmos DB Built-in Data Contributor** (ID: `00000000-0000-0000-0000-000000000002`) | `cosmos-medimg-poc-x7lz4j` account |

The `Cosmos DB Built-in Data Contributor` role grants:
- Read items
- Write items (create, upsert, replace, delete)
- Read container and database metadata

The `id-medimg-poc-func` UAMI (Principal ID: `1dded4c7-81e9-4729-a0ac-39e9bb042ad5`, Client ID: `2b0ab27c-587b-4510-a73a-ee03de3a2c3f`) is assigned to the Function App. The Function SDK obtains a token via `DefaultAzureCredential` → Managed Identity token endpoint.

> [!IMPORTANT]
> Workstation access to Cosmos DB data plane is blocked by the VNet filter (only `snet-medimg-poc-func` is allowed). Direct `az cosmosdb sql item list` from a workstation returns HTTP 403. This is correct behaviour — the firewall is working as intended.

---

## 6. Document Schema

The function writes one document per DICOM upload. The `id` field is set to the `SOPInstanceUID` to enable natural idempotency.

**Example document** (from Phase 7 E2E test, synthetic data only):

```json
{
  "id": "1.2.840.10008.5.1.4.1.1.2.001",
  "PatientID": "SYNTHETIC-PATIENT-001",
  "StudyDate": "2026-11-27",
  "StudyDateRaw": "20261127",
  "Modality": "CT",
  "StudyInstanceUID": "1.2.840.10008.5.1.4.1.1.2",
  "SeriesInstanceUID": "1.2.840.10008.5.1.4.1.1.2.001",
  "SOPInstanceUID": "1.2.840.10008.5.1.4.1.1.2.001",
  "SOPClassUID": "1.2.840.10008.5.1.4.1.1.2",
  "BitsAllocated": 16,
  "BitsStored": 16,
  "HighBit": 15,
  "PixelRepresentation": 0,
  "sourceContainer": "raw-imaging",
  "blobName": "synthetic-ct-study-001.dcm",
  "blobETag": "0x8DF4C720599B994",
  "dataClassification": "Synthetic-Non-PHI",
  "lifecycleStatus": "Ingested-Hot",
  "ingestedAtUtc": "2026-11-27T10:34:35.000Z"
}
```

### Field inventory

| Field | Source | Notes |
|---|---|---|
| `id` | `SOPInstanceUID` | Cosmos document ID; enables upsert idempotency |
| `PatientID` | DICOM tag `(0010,0020)` | Stored in Cosmos; **never logged** (PHI protection) |
| `StudyDate` | DICOM tag `(0008,0020)` parsed | ISO 8601 format: `YYYY-MM-DD` |
| `StudyDateRaw` | DICOM tag `(0008,0020)` raw | DICOM format: `YYYYMMDD` |
| `Modality` | DICOM tag `(0008,0060)` | e.g., CT, MR, CR, DX |
| `StudyInstanceUID` | DICOM tag `(0020,000D)` | Partition key |
| `SeriesInstanceUID` | DICOM tag `(0020,000E)` | Series grouping |
| `SOPInstanceUID` | DICOM tag `(0008,0018)` | Document ID |
| `SOPClassUID` | DICOM tag `(0008,0016)` | DICOM storage class |
| `BitsAllocated` | DICOM tag `(0028,0100)` | Pixel data depth |
| `sourceContainer` | Injected by function | Always `raw-imaging` |
| `blobName` | From Event Grid URL | Blob path within container |
| `blobETag` | From Event Grid `eTag` field | Used for idempotency check |
| `dataClassification` | Injected by function | `Synthetic-Non-PHI` (POC) |
| `lifecycleStatus` | Injected by function | `Ingested-Hot` on initial ingest |
| `ingestedAtUtc` | Function timestamp | UTC ISO 8601 |

> [!CAUTION]
> `PatientID` is stored in Cosmos DB. In production with real DICOM, this constitutes Protected Health Information (PHI). Access to Cosmos DB must be restricted to authorised application identities only. Never surface `PatientID` in logs, monitoring dashboards, or error messages.

---

## 7. Idempotency Design

### Why idempotency is required

Event Grid guarantees **at-least-once** delivery. A single blob upload can result in multiple `BlobCreated` events being delivered (due to retries, network issues, or platform-level redelivery). The function must handle duplicate events without creating duplicate Cosmos documents.

### Two-layer idempotency

**Layer 1 — ETag comparison (blob metadata)**

```python
# dicom_processor.py
stored_etag = blob_metadata.get("dicom_processed_etag", "")
current_etag = event_data.get("eTag", "")
if stored_etag == current_etag:
    return {"status": "already_processed", "skipped": True}
```

If the blob has not changed (same ETag), the function exits without re-processing. This handles the case where Event Grid redelivers the same event.

**Layer 2 — Cosmos upsert with conflict handling**

```python
# dicom_processor.py
try:
    container.upsert_item(document)
    result = "created"
except CosmosResourceExistsError:
    container.replace_item(document["id"], document)
    result = "duplicate_updated"
```

If Layer 1 is bypassed (different ETag from a re-upload), the Cosmos upsert either creates a new document or updates the existing one. `DocumentCount` remains at 1 for the same `SOPInstanceUID`.

### E2E idempotency evidence

| Event | ETag | Cosmos Result | DocumentCount |
|---|---|---|---|
| Upload 1 (10:32Z) | `0x8DF4C71B17C7AE8` | `created` | 1 |
| Upload 2 (10:34Z) | `0x8DF4C720599B994` | `duplicate_updated` | 1 (unchanged) |

---

## 8. Network Isolation

```mermaid
flowchart LR
    FuncApp["Azure Function<br/>func-medimg-poc-dq0qhr<br/>snet-medimg-poc-func"]
    Cosmos["Cosmos DB<br/>cosmos-medimg-poc-x7lz4j<br/>VNet filter: snet-medimg-poc-func only"]
    WS["Workstation<br/>(public internet)"]

    FuncApp -- "Entra ID token<br/>via VNet" --> Cosmos
    WS -. "HTTP 403<br/>Forbidden" .-> Cosmos
```

The Cosmos DB account has `is_virtual_network_filter_enabled = true` with a single allowed subnet: `snet-medimg-poc-func` (10.20.1.0/24). The Function App runs in this subnet via Flex Consumption VNet integration.

Workstation access to Cosmos data plane is blocked by design. The 403 response during the Phase 7 test was verified as correct behaviour, not a failure.

---

## 9. Performance and Capacity Model

### Serverless vs Provisioned — why Serverless for this POC

| Property | Serverless | Provisioned (minimum) |
|---|---|---|
| **Cost at zero load** | \$0.00/mo | ~\$23+/mo (400 RU/s minimum) |
| **Cost at POC load** | ~\$0.00/mo (free grant) | ~\$23/mo |
| **Burst capability** | Up to 20,000 RU/s burst (single region) | Fixed (requires manual scale) |
| **Geo-replication** | ❌ Not supported | ✅ Supported |
| **SLA** | 99.9% | 99.999% (multi-region) |

For a POC with synthetic DICOM at < 1,000 operations/month, Serverless is the correct choice. Production medical imaging workloads require Provisioned Throughput with geo-replication.

### RU estimates for DICOM document operations

| Operation | Estimated RU |
|---|---|
| Write (upsert ~1KB document) | ~6–10 RU |
| Point read by `id` + partition key | ~1 RU |
| Cross-partition query (Modality filter) | 5–50 RU (depends on result set) |

---

## 10. E2E Verified Metrics

**Test date:** 2026-11-27 (Phase 7 E2E test)
**Minimum metric resolution:** PT5M (PT1M returns BadRequest for Cosmos serverless)

| Time (UTC) | Metric | Value | Explanation |
|---|---|---|---|
| 10:30Z | `DocumentCount` | 0 → **1** | First DICOM document created |
| 10:30Z | `TotalRequests` | **4** | Write + read operations during first ingest |
| 10:35Z | `DocumentCount` | **1** | Unchanged — idempotency confirmed |
| 10:35Z | `TotalRequests` | **8** | Additional read + update during second ingest |

> [!NOTE]
> `DocumentCount` metric uses a PT5M minimum granularity for Cosmos DB Serverless. Querying with PT1M interval returns a `BadRequest` error. Use `--interval PT5M` in `az monitor metrics list` calls.

---

## 11. Query Patterns

### Within-partition query (O(1) — preferred)

Retrieve all documents for a specific study (all series/SOPs):

```sql
SELECT * FROM c WHERE c.StudyInstanceUID = '1.2.840.10008.5.1.4.1.1.2'
```

This query executes within a single partition. RU cost is proportional to result count only.

### Cross-partition query (fan-out — avoid at scale)

Filter by modality and study date:

```sql
SELECT * FROM c WHERE c.Modality = 'CT' AND c.StudyDate >= '2026-01-01'
```

This query fans out across all partitions. Acceptable for small datasets; for production, add a composite index on `(Modality, StudyDate)` or use a secondary index strategy.

### Point read by SOPInstanceUID

```python
# O(1) — requires both id and partition key
item = container.read_item(
    item=sop_instance_uid,       # document id
    partition_key=study_uid      # partition key value
)
```

---

## 12. Terraform Configuration

**File:** `terraform/cosmosdb.tf`

```hcl
resource "azurerm_cosmosdb_account" "main" {
  name                = "cosmos-medimg-poc-${random_string.suffix.result}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  offer_type          = "Standard"
  kind                = "GlobalDocumentDB"

  local_authentication_disabled = true

  consistency_policy {
    consistency_level = "Session"
  }

  capabilities {
    name = "EnableServerless"
  }

  geo_location {
    location          = azurerm_resource_group.main.location
    failover_priority = 0
  }

  is_virtual_network_filter_enabled = true

  virtual_network_rule {
    id                                   = azurerm_subnet.func.id
    ignore_missing_vnet_service_endpoint = false
  }

  tags = local.common_tags
}

resource "azurerm_cosmosdb_sql_database" "main" {
  name                = "MedicalImagingDB"
  resource_group_name = azurerm_resource_group.main.name
  account_name        = azurerm_cosmosdb_account.main.name
}

resource "azurerm_cosmosdb_sql_container" "dicom_metadata" {
  name                = "DicomMetadata"
  resource_group_name = azurerm_resource_group.main.name
  account_name        = azurerm_cosmosdb_account.main.name
  database_name       = azurerm_cosmosdb_sql_database.main.name
  partition_key_paths = ["/StudyInstanceUID"]
  partition_key_version = 2
}

resource "azurerm_cosmosdb_sql_role_assignment" "func_data_contributor" {
  resource_group_name = azurerm_resource_group.main.name
  account_name        = azurerm_cosmosdb_account.main.name
  role_definition_id  = "${azurerm_cosmosdb_account.main.id}/sqlRoleDefinitions/00000000-0000-0000-0000-000000000002"
  principal_id        = azurerm_user_assigned_identity.func.principal_id
  scope               = azurerm_cosmosdb_account.main.id
}
```

---

## 13. Production Gaps

| Gap | Current State | Production Requirement | Priority |
|---|---|---|---|
| **Single region** | centralindia only | Multi-region write (geo-redundancy) | P0 |
| **No geo-replication** | Serverless blocks geo-replication | Switch to Provisioned + multi-region | P0 |
| **Workstation access blocked** | 403 by design | Use managed readback path (Function or approved jumpbox) | P1 |
| **No diagnostic settings** | Cosmos metrics only via Monitor | Route Cosmos logs to Log Analytics | P1 |
| **No TTL on documents** | Documents persist forever | Define archival/expiry TTL policy | P2 |
| **No unique key policy** | Idempotency is application-layer only | Add Cosmos unique key on `SOPInstanceUID` | P2 |
| **Default indexing policy** | All paths indexed | Tune index to relevant query fields — reduce RU/write | P2 |
| **No CMK** | Microsoft-managed keys | Customer-managed key in Key Vault | P0 |

---

*Document generated from verified Terraform source, Python function source, and Phase 7 E2E test evidence. No synthetic data fabricated.*
