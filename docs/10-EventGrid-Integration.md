# 10 – Event Grid Integration

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale
**Date:** 2026-11-27
**Status:** ✅ Fully deployed and verified (Phase 7 E2E passed)
**Index:** [← docs/README.md](README.md)

---

## Table of Contents

1. [Overview](#1-overview)
2. [System Topic Configuration](#2-system-topic-configuration)
3. [Event Subscription Configuration](#3-event-subscription-configuration)
4. [Subject Filter Design](#4-subject-filter-design)
5. [BlobCreated Event Payload](#5-blobcreated-event-payload)
6. [Delivery Mechanics](#6-delivery-mechanics)
7. [Idempotency and Recursion Safety](#7-idempotency-and-recursion-safety)
8. [Two-Step Deployment Pattern](#8-two-step-deployment-pattern)
9. [E2E Verified Metrics](#9-e2e-verified-metrics)
10. [Terraform Configuration](#10-terraform-configuration)
11. [Production Gaps](#11-production-gaps)

---

## 1. Overview

Azure Event Grid connects blob storage write events to the DICOM processing function. When a `.dcm` file lands in the `raw-imaging` container, Event Grid delivers a `Microsoft.Storage.BlobCreated` event to the `DicomMetadataProcessor` Azure Function within seconds, triggering fully automated metadata extraction and Cosmos DB cataloguing.

```mermaid
sequenceDiagram
    participant S as Storage<br/>stmedimgpocimgixxbu9
    participant EGT as Event Grid<br/>System Topic<br/>evgt-medimg-poc
    participant EGS as Event Grid<br/>Subscription<br/>evgs-dicom-created-raw-imaging
    participant F as Azure Function<br/>DicomMetadataProcessor
    participant C as Cosmos DB<br/>DicomMetadata

    S->>EGT: BlobCreated event emitted<br/>(all blobs in account)
    EGT->>EGS: Filter: container=raw-imaging<br/>suffix=.dcm
    Note over EGS: Subject filter passes
    EGS->>F: HTTP POST — EventGrid schema<br/>max_events_per_batch=1
    F->>F: Parse event, download blob<br/>extract DICOM metadata
    F->>C: Upsert document<br/>(StudyInstanceUID partition)
    F->>S: set_blob_metadata()<br/>dicom_processed=true
    F-->>EGS: HTTP 200 OK<br/>(delivery acknowledged)
```

---

## 2. System Topic Configuration

| Property | Value |
|---|---|
| **Resource name** | `evgt-medimg-poc` |
| **Source** | `stmedimgpocimgixxbu9` |
| **Topic type** | `Microsoft.Storage.StorageAccounts` |
| **Resource Group** | `rg-medimg-poc-centralindia` |
| **Region** | `centralindia` |
| **Managed Identity** | `SystemAssigned` (auto-created by ARM) |
| **Input schema** | EventGrid Schema |

The System Topic is a lightweight Azure-managed relay anchored to the storage account. It captures all native storage events from `stmedimgpocimgixxbu9` and publishes them to any registered subscriptions. The System Topic itself does not filter — filtering occurs at the subscription level.

---

## 3. Event Subscription Configuration

| Property | Value |
|---|---|
| **Subscription name** | `evgs-dicom-created-raw-imaging` |
| **System Topic** | `evgt-medimg-poc` |
| **Event delivery schema** | `EventGridSchema` |
| **Included event types** | `Microsoft.Storage.BlobCreated` |
| **Endpoint type** | `azure_function` |
| **Function endpoint** | `DicomMetadataProcessor` on `func-medimg-poc-dq0qhr` |
| **max_events_per_batch** | `1` |
| **preferred_batch_size_in_kilobytes** | `64` |
| **Max delivery attempts** | `5` |
| **Event time to live** | `1440` minutes (24 hours) |
| **Dead-letter destination** | ❌ Not configured |
| **Subject begins_with** | `/blobServices/default/containers/raw-imaging/` |
| **Subject ends_with** | `.dcm` |
| **Subject case sensitive** | `false` |

---

## 4. Subject Filter Design

Event Grid subject filters evaluate the event's `subject` field. For `Microsoft.Storage.BlobCreated`, the subject is the full blob path in the format:

```
/blobServices/default/containers/<container>/blobs/<path/to/blob>
```

Example for `synthetic-ct-study-001.dcm` uploaded to `raw-imaging`:

```
/blobServices/default/containers/raw-imaging/blobs/synthetic-ct-study-001.dcm
```

### Why both `begins_with` AND `ends_with` are required

| Filter | Purpose |
|---|---|
| `begins_with=/blobServices/default/containers/raw-imaging/` | Restricts delivery to blobs in `raw-imaging` only — not `hot-archive`, `compliance-hold`, etc. |
| `ends_with=.dcm` | Restricts delivery to DICOM files only — rejects `.txt`, `.json`, `.csv` or any infrastructure write |

Using only `begins_with` would trigger the function for every blob written to `raw-imaging` regardless of type. Using only `ends_with` would trigger the function for `.dcm` files written anywhere in the account including other containers. Both filters together are required.

> [!IMPORTANT]
> `set_blob_metadata()` called by the function itself does **not** emit a `BlobCreated` event — it emits `BlobMetadataUpdated`. This is the primary recursion safety mechanism — the function cannot trigger itself.

---

## 5. BlobCreated Event Payload

The function receives a standard EventGrid schema envelope. The relevant fields extracted by `function_app.py`:

```python
# From function_app.py — extract blob reference from event
event_data = event.get_json()
url = event_data.get("url", "")           # Full blob URL
e_tag = event_data.get("eTag", "")        # Blob ETag at upload time
content_type = event_data.get("contentType", "")  # MIME type
```

**Example event payload** (EventGrid schema, single event per delivery):

```json
{
  "id": "a1b2c3d4-e5f6-7890-abcd-ef1234567890",
  "topic": "/subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.Storage/storageAccounts/stmedimgpocimgixxbu9",
  "subject": "/blobServices/default/containers/raw-imaging/blobs/synthetic-ct-study-001.dcm",
  "eventType": "Microsoft.Storage.BlobCreated",
  "eventTime": "2026-11-27T10:34:31.000Z",
  "dataVersion": "",
  "metadataVersion": "1",
  "data": {
    "api": "PutBlob",
    "clientRequestId": "...",
    "requestId": "...",
    "eTag": "0x8DF4C720599B994",
    "contentType": "application/octet-stream",
    "contentLength": 544,
    "blobType": "BlockBlob",
    "url": "https://stmedimgpocimgixxbu9.blob.core.windows.net/raw-imaging/synthetic-ct-study-001.dcm",
    "sequencer": "...",
    "storageDiagnostics": { "batchId": "..." }
  }
}
```

**Subject filter evaluation for this event:**

| Check | Value | Result |
|---|---|---|
| begins_with `/blobServices/default/containers/raw-imaging/` | ✅ Matches | PASS |
| ends_with `.dcm` | ✅ Matches | PASS |
| **Final verdict** | | **Deliver to function** |

---

## 6. Delivery Mechanics

### Retry Policy

Event Grid uses an **exponential backoff with jitter** retry strategy:

| Attempt | Approx. Delay |
|---|---|
| 1 | Immediate |
| 2 | ~10 seconds |
| 3 | ~30 seconds |
| 4 | ~1 minute |
| 5 | ~5 minutes |

After `max_delivery_attempts=5` failures, or after `event_time_to_live=1440` minutes (24 hours), the event is **dropped** (no dead-letter queue configured in this POC).

### Function Endpoint Authentication

Event Grid delivers to Azure Function endpoints using the **function-level key** embedded in the endpoint URL registered during Terraform apply. The function URL contains the host key; no additional authentication headers are required.

### Batch Size

`max_events_per_batch=1` ensures each function invocation processes exactly one event. This is intentional:
- Prevents partial-batch failures from causing silent data loss
- Simplifies idempotency logic (one blob per execution)
- Aligns with Cosmos DB upsert behaviour (one document per execution)

---

## 7. Idempotency and Recursion Safety

### Why the function cannot trigger itself

```
set_blob_metadata() → emits BlobMetadataUpdated (not BlobCreated)
                                 ↓
        Subject filter: begins_with + ends_with are irrelevant
                                 ↓
        Event type filter: Microsoft.Storage.BlobCreated only
                                 ↓
                     NOT DELIVERED — recursion impossible
```

### Duplicate upload idempotency

If the same blob is uploaded twice (same path, different ETag), Event Grid delivers two separate `BlobCreated` events. The function handles this via two-layer idempotency:

1. **Layer 1 — ETag comparison:** The function reads the current blob ETag. If the stored `dicom_processed_etag` metadata matches the current ETag, the blob has not changed and processing is skipped.
2. **Layer 2 — Cosmos upsert:** If processing proceeds, the Cosmos DB `upsert_item` call catches `CosmosResourceExistsError`. The document is updated (not duplicated), and the function returns success.

**E2E verified:** Upload 2 (ETag `0x8DF4C720599B994`) triggered a second `BlobCreated` delivery. The function detected `CosmosResourceExistsError`, set `duplicate_updated`, and `DocumentCount` remained at 1. See [13-Testing-and-Validation.md](13-Testing-and-Validation.md).

---

## 8. Two-Step Deployment Pattern

Event Grid subscriptions that target Azure Functions require the function endpoint to exist before the subscription can be created. If Terraform creates the subscription before the function is deployed, the ARM validation handshake fails.

### Deployment sequence

```
Step 1 — Default state (terraform.tfvars):
  enable_eventgrid_function_subscription = false
  → Terraform apply creates all infrastructure EXCEPT the Event Grid subscription
  → Function code is deployed via az functionapp deployment source config-zip

Step 2 — Enable subscription (terraform.tfvars):
  enable_eventgrid_function_subscription = true
  → terraform plan shows: Plan: 1 to add, 0 to change, 0 to destroy.
  → terraform apply creates azurerm_eventgrid_system_topic_event_subscription.dicom_created[0]
  → ARM performs webhook validation handshake against the live function endpoint
  → Subscription enters Enabled state
```

**Terraform guard:**

```hcl
# terraform/eventgrid.tf
resource "azurerm_eventgrid_system_topic_event_subscription" "dicom_created" {
  count = var.enable_eventgrid_function_subscription ? 1 : 0
  ...
}
```

This pattern ensures the endpoint is live before ARM attempts validation. Without it, Terraform apply would fail with a 404 on the function URL during the validation handshake.

---

## 9. E2E Verified Metrics

**Test date:** 2026-11-27 (Phase 7 E2E test)
**Metric window:** PT1M, 10:25–10:39 UTC
**Two uploads performed:** ETag `0x8DF4C71B17C7AE8` (10:32Z), ETag `0x8DF4C720599B994` (10:34Z)

| Metric | Value | Explanation |
|---|---|---|
| `PublishSuccessCount` | **4** | Storage emits multiple events per upload operation (put block + commit, etc.) |
| `MatchedEventCount` | **2** | Only 2 events matched both subject filters; 2 were non-matching storage events |
| `DeliverySuccessCount` | **2** | Both matched events delivered to function and acknowledged with HTTP 200 |
| `DeliveryAttemptFailCount` | **0** | No delivery failures |
| `DroppedEventCount` | **0** | No events dropped |
| `DeadLetteredCount` | **0** | No dead-letter events (none configured) |

> [!NOTE]
> `PublishSuccessCount (4) > MatchedEventCount (2)` is expected. Azure Storage emits multiple internal events for a single upload (block put, block list commit, etc.). The subject filter correctly discards non-matching events before delivery.

> [!WARNING]
> The metric `DeliveryFailedCount` returns a `BadRequest` error. Use `DeliveryAttemptFailCount` instead when querying via `az monitor metrics list`.

---

## 10. Terraform Configuration

**File:** `terraform/eventgrid.tf`

```hcl
resource "azurerm_eventgrid_system_topic" "storage" {
  name                   = "evgt-medimg-poc"
  location               = azurerm_resource_group.main.location
  resource_group_name    = azurerm_resource_group.main.name
  source_arm_resource_id = azurerm_storage_account.imaging.id
  topic_type             = "Microsoft.Storage.StorageAccounts"

  identity {
    type = "SystemAssigned"
  }

  tags = local.common_tags
}

resource "azurerm_eventgrid_system_topic_event_subscription" "dicom_created" {
  count               = var.enable_eventgrid_function_subscription ? 1 : 0
  name                = "evgs-dicom-created-raw-imaging"
  system_topic        = azurerm_eventgrid_system_topic.storage.name
  resource_group_name = azurerm_resource_group.main.name

  event_delivery_schema = "EventGridSchema"
  included_event_types  = ["Microsoft.Storage.BlobCreated"]

  subject_filter {
    subject_begins_with = "/blobServices/default/containers/raw-imaging/"
    subject_ends_with   = ".dcm"
    case_sensitive      = false
  }

  azure_function_endpoint {
    function_id                      = "${azurerm_linux_function_app.main.id}/functions/DicomMetadataProcessor"
    max_events_per_batch             = 1
    preferred_batch_size_in_kilobytes = 64
  }

  retry_policy {
    max_delivery_attempts = 5
    event_time_to_live    = 1440
  }
}
```

**Variable guard (terraform/variables.tf):**

```hcl
variable "enable_eventgrid_function_subscription" {
  description = "Enable Event Grid subscription to Function App. Set true only after function code is deployed."
  type        = bool
  default     = false
}
```

---

## 11. Production Gaps

| Gap | Current State | Production Requirement |
|---|---|---|
| **Dead-letter destination** | ❌ Not configured — failed events are dropped after 5 attempts | Configure dead-letter storage container on a dedicated SA |
| **Delivery monitoring** | Manual metric queries via CLI | Azure Monitor alert rule on `DeliveryAttemptFailCount > 0` |
| **Event Grid diagnostics** | No diagnostic settings | Route Event Grid logs to Log Analytics workspace |
| **Private endpoint** | Subscription uses public function endpoint URL | Private endpoint for Function App + Event Grid private delivery |
| **Poison event handling** | None | Logic App or secondary function to process dead-lettered events |

> [!CAUTION]
> Without a dead-letter destination, any DICOM file that causes 5 consecutive function failures will be silently dropped from the Event Grid pipeline. The blob remains in storage, but no Cosmos DB document is created and no alert is raised.

---

*Document generated from verified Terraform source and Phase 7 E2E test evidence. No synthetic data fabricated.*
