# 09 – DICOM Processing Workflow

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale (POC)
**Date:** 2026-11-27
**Back to:** [docs/README.md](./README.md)

---

## 1. Overview

The DICOM processing pipeline is a **serverless, event-driven, idempotent** workflow that runs automatically whenever a `.dcm` file lands in the `raw-imaging` container:

1. Azure Event Grid delivers a `BlobCreated` event to `DicomMetadataProcessor`
2. The Function downloads the DICOM blob using Managed Identity
3. `pydicom` parses the DICOM header (without loading pixel data)
4. Extracted metadata is persisted as a JSON document in Cosmos DB
5. Non-PHI lifecycle metadata is written back to the blob
6. Event Grid retries on transient failures (up to 5 attempts, 24hr TTL)

---

## 2. Code Structure

| File | Purpose |
|---|---|
| `functions/function_app.py` | Azure Functions v2 app entrypoint; defines `DicomMetadataProcessor` trigger |
| `functions/dicom_processor.py` | Core pipeline: config, URL parsing, DICOM extraction, Cosmos insert, blob metadata |
| `functions/host.json` | Extension bundle config (v4), log levels |
| `functions/requirements.txt` | Python package dependencies |
| `functions/test_dicom_processor.py` | 6 unit tests (all pass, 0.024s) |

**Installed package versions:**

```
azure-functions==1.26.0
azure-identity==1.27.0
azure-storage-blob==12.31.1
azure-cosmos==4.17.1
pydicom==3.0.2
```

---

## 3. Function Entry Point (`function_app.py`)

```python
app = func.FunctionApp()

@app.function_name(name="DicomMetadataProcessor")
@app.event_grid_trigger(arg_name="event")
def dicom_metadata_processor(event: func.EventGridEvent) -> None:
    """Handle Microsoft.Storage.BlobCreated events for synthetic DICOM files."""
    event_id  = event.id
    event_type = event.event_type
    payload    = event.get_json() or {}
    blob_url   = payload.get("url", "")
    etag       = payload.get("eTag", "")

    if not blob_url:
        logger.error("Received Event Grid event without blob url. event_id=%s", event_id)
        return

    process_dicom_blob_event(
        event_id=event_id,
        event_type=event_type,
        blob_url=blob_url,
        etag=etag,
    )
```

---

## 4. Pipeline Configuration (`PipelineConfig`)

All configuration is loaded from Function App environment variables — no hardcoded values:

```python
@classmethod
def from_env(cls) -> "PipelineConfig":
    raw_containers = os.environ.get("ALLOWED_SOURCE_CONTAINERS", "raw-imaging")
    allowed = tuple(c.strip() for c in raw_containers.split(",") if c.strip())
    return cls(
        imaging_blob_endpoint = os.environ["IMAGING_STORAGE_BLOB_ENDPOINT"],
        cosmos_endpoint       = os.environ["COSMOS_ENDPOINT"],
        cosmos_database_name  = os.environ.get("COSMOS_DATABASE_NAME", "MedicalImagingDB"),
        cosmos_container_name = os.environ.get("COSMOS_CONTAINER_NAME", "DicomMetadata"),
        managed_identity_client_id = os.environ.get("MANAGED_IDENTITY_CLIENT_ID") or None,
        allowed_containers    = allowed,
    )
```

| Environment Variable | Value (from Terraform) | Purpose |
|---|---|---|
| `IMAGING_STORAGE_BLOB_ENDPOINT` | `https://stmedimgpocimgixxbu9.blob.core.windows.net/` | DICOM source storage |
| `COSMOS_ENDPOINT` | `https://cosmos-medimg-poc-x7lz4j.documents.azure.com:443/` | Cosmos DB endpoint |
| `COSMOS_DATABASE_NAME` | `MedicalImagingDB` | Target database |
| `COSMOS_CONTAINER_NAME` | `DicomMetadata` | Target container |
| `MANAGED_IDENTITY_CLIENT_ID` | `2b0ab27c-587b-4510-a73a-ee03de3a2c3f` | UAMI for auth |
| `ALLOWED_SOURCE_CONTAINERS` | `raw-imaging` | Defense-in-depth allowlist |
| `AzureWebJobsStorage__credential` | `managedidentity` | Host storage auth |
| `AzureWebJobsStorage__clientId` | `2b0ab27c-587b-4510-a73a-ee03de3a2c3f` | Host storage identity |

---

## 5. Detailed Processing Flow

```mermaid
flowchart TD
    A["Receive EventGridEvent\n{id, event_type, payload}"] --> B
    B["Extract blob_url, etag\nfrom payload"] --> C
    C["parse_blob_url(blob_url)\n→ container_name, blob_name"] --> D
    D{"container_name\nin ALLOWED_SOURCE_CONTAINERS?"}
    D -->|No| E["return skipped\ncontainer_not_in_scope"]
    D -->|Yes| F
    F{"blob_name.lower()\n.endswith('.dcm')?"}
    F -->|No| G["return skipped\nnon_dcm_extension"]
    F -->|Yes| H
    H["build_credential(managed_identity_client_id)\n→ ManagedIdentityCredential or DefaultAzureCredential"] --> I
    I["BlobServiceClient.get_blob_client()\nget_blob_properties()"] --> J
    J{"dicom_processed==true\nAND\ndicom_processed_etag==etag?"}
    J -->|Yes| K["return duplicate_skipped\n(Layer 1 idempotency — fast path)"]
    J -->|No| L
    L["download_blob().readall()\n→ DICOM bytes"] --> M
    M["extract_dicom_metadata(bytes, container, blob, etag)\n→ pydicom.dcmread(BytesIO, stop_before_pixels=True, force=False)\n→ validate SOPInstanceUID, StudyInstanceUID, SeriesInstanceUID\n→ build document dict"] --> N
    N{"Valid DICOM?"}
    N -->|No: InvalidDicomError\nor missing UIDs| O["raise PermanentDicomProcessingError\nreturn invalid_dicom\n(no retry)"]
    N -->|Yes| P
    P["CosmosClient.create_item(metadata_doc)"] --> Q
    Q{"CosmosResourceExistsError?"}
    Q -->|Yes| R["duplicate_in_cosmos = True\n(Layer 2 idempotency)"]
    Q -->|No| S["Document created\nduplicate_in_cosmos = False"]
    R --> T
    S --> T
    T["blob_client.set_blob_metadata({...non-PHI metadata...})"] --> U
    U{"duplicate_in_cosmos?"}
    U -->|Yes| V["return duplicate_updated"]
    U -->|No| W["return processed"]
```

---

## 6. DICOM Metadata Extraction

```python
def extract_dicom_metadata(dicom_bytes, source_container, blob_name, etag):
    dataset = pydicom.dcmread(BytesIO(dicom_bytes), stop_before_pixels=True, force=False)

    sop_uid   = str(getattr(dataset, "SOPInstanceUID",   "") or "").strip()
    study_uid = str(getattr(dataset, "StudyInstanceUID", "") or "").strip()
    series_uid = str(getattr(dataset, "SeriesInstanceUID","") or "").strip()

    if not sop_uid or not study_uid or not series_uid:
        raise PermanentDicomProcessingError("Missing mandatory UID(s)")

    return {
        "id":               _sanitize_cosmos_id(sop_uid),   # Cosmos document ID
        "PatientID":        str(getattr(dataset, "PatientID", "SYNTHETIC-UNKNOWN") or "SYNTHETIC-UNKNOWN"),
        "StudyDate":        _normalize_dicom_date(str(getattr(dataset, "StudyDate", "") or "")),
        "StudyDateRaw":     str(getattr(dataset, "StudyDate", "") or ""),
        "Modality":         str(getattr(dataset, "Modality", "OT") or "OT"),
        "StudyInstanceUID": study_uid,
        "SeriesInstanceUID": series_uid,
        "SOPInstanceUID":   sop_uid,
        "sourceContainer":  source_container,
        "blobName":         blob_name,
        "blobETag":         etag,
        "dataClassification": "Synthetic-Non-PHI",
        "lifecycleStatus":  "Ingested-Hot",
        "ingestedAtUtc":    datetime.now(timezone.utc).isoformat(),
    }
```

**Key pydicom settings:**
- `stop_before_pixels=True` — stops parsing after DICOM header tags; skips pixel data (`(7FE0,0010)`). Critical for performance: CT/MRI pixel arrays can be 50–500 MB while headers are <10 KB.
- `force=False` — strict DICOM validation; non-DICOM files raise `InvalidDicomError` → `PermanentDicomProcessingError`.
- `StudyDate` normalized from `YYYYMMDD` → `YYYY-MM-DD` for ISO 8601 compliance.

---

## 7. Cosmos DB Document Structure

Example from E2E test (2026-11-27):

```json
{
  "id": "2.25.198765432109876543210987654321",
  "PatientID": "SYNTHETIC-PATIENT-001",
  "StudyDate": "2026-11-27",
  "StudyDateRaw": "20261127",
  "Modality": "CT",
  "StudyInstanceUID": "2.25.198765432109876543210987654321",
  "SeriesInstanceUID": "2.25.987654321098765432109876543210",
  "SOPInstanceUID": "2.25.198765432109876543210987654321",
  "sourceContainer": "raw-imaging",
  "blobName": "synthetic-ct-study-001.dcm",
  "blobETag": "\"0x8DF4C720599B994\"",
  "dataClassification": "Synthetic-Non-PHI",
  "lifecycleStatus": "Ingested-Hot",
  "ingestedAtUtc": "2026-11-27T10:33:xxZ"
}
```

---

## 8. Blob Metadata Written (Non-PHI Only)

After successful Cosmos insert, the pipeline writes these metadata keys to the blob:

| Key | Example Value | Purpose |
|---|---|---|
| `acquisition_date` | `2026-11-27` | Normalized study date for lifecycle tagging |
| `modality` | `CT` | DICOM modality (CT, MRI, XR, etc.) |
| `lifecycle_managed` | `true` | Marks blob as under lifecycle management |
| `dicom_processed` | `true` | Idempotency flag — Layer 1 check reads this |
| `dicom_processed_etag` | `"0x8DF4C720599B994"` | ETag at time of processing — exact Layer 1 match |

> [!IMPORTANT]
> `PatientID` is **never** written to blob metadata. All 5 metadata keys are non-PHI lifecycle information. `set_blob_metadata()` does NOT trigger a new `BlobCreated` event — there is no recursion risk.

---

## 9. Idempotency Design (Two-Layer)

| Layer | Trigger | Mechanism | Result |
|---|---|---|---|
| **Layer 1 (fast-path)** | Same blob ETag re-delivered | Check `dicom_processed==true` AND `dicom_processed_etag==etag` before download | `duplicate_skipped` — no blob download, no Cosmos call |
| **Layer 2 (Cosmos)** | Different ETag (blob overwritten) but same SOPInstanceUID in Cosmos | `create_item()` raises `CosmosResourceExistsError` | `duplicate_updated` — Cosmos item unchanged, blob metadata updated with new ETag |

**Observed E2E behaviour (2026-11-27):**
- Upload 1 (ETag `0x8DF4C71B17C7AE8`) → `processed` → Cosmos DocumentCount: 0→1
- Upload 2 (ETag `0x8DF4C720599B994`) → Layer 1 bypassed (new ETag) → Layer 2: `CosmosResourceExistsError` → `duplicate_updated` → Cosmos DocumentCount stayed at 1

---

## 10. Error Handling and Retry Strategy

| Exception | Type | Action |
|---|---|---|
| `PermanentDicomProcessingError` | Permanent (invalid DICOM, missing UIDs, bad URL) | Return `invalid_dicom` status; **not re-raised** (prevents Event Grid retry) |
| `HttpResponseError` / `CosmosHttpResponseError` with status 408/429/500/502/503/504 | Transient | **Re-raise** → Event Grid retries (up to 5 attempts, 24hr TTL) |
| Other `AzureError` | Transient | **Re-raise** → Event Grid retries |
| Unknown exception | Unknown | **Re-raise** → Event Grid retries |

---

## 11. PHI Protection in Logging

```python
# SAFE — only logs non-identifying hash prefix
uid_digest = hashlib.sha256(metadata_doc["SOPInstanceUID"].encode()).hexdigest()[:12]
logger.info(
    "DICOM metadata processed. event_id=%s container=%s modality=%s study_date=%s sop_sha256=%s duplicate=%s",
    event_id, container_name, metadata_doc["Modality"], metadata_doc["StudyDate"],
    uid_digest, duplicate_in_cosmos
)
# PatientID is NEVER referenced in any logger.* call
```

---

## 12. Unit Tests (6 Tests, All Passed)

```
Ran 6 tests in 0.024s   OK
```

| Test | Verifies |
|---|---|
| `test_parse_blob_url` | URL parser correctly extracts `container=raw-imaging`, `blob=2026/11/study01.dcm` |
| `test_extract_synthetic_dicom_metadata` | All fields populated correctly; StudyDate normalised to `2026-11-27`; `dataClassification=Synthetic-Non-PHI` |
| `test_invalid_dicom_raises_permanent_error` | `b"not-a-dicom-file"` raises `PermanentDicomProcessingError` |
| `test_end_to_end_mocked_no_patient_id_in_logs` | PatientID `SYNTH-SECRET-ID-999` does NOT appear in any log output; blob metadata set; `create_item` called |
| `test_duplicate_etag_skips_reprocessing` | Same ETag → `duplicate_skipped`; `CosmosClient` never instantiated |
| `test_duplicate_cosmos_item_handled_idempotently` | `CosmosResourceExistsError` → `duplicate_updated` (not an unhandled exception) |

---

*Next: [10 – Event Grid Integration](./10-EventGrid-Integration.md)*
