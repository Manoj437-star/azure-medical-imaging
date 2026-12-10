"""DICOM metadata extraction and Cosmos DB persistence helpers.

Security & Privacy:
- Authenticates exclusively via Managed Identity (or DefaultAzureCredential locally).
- Never logs PatientID, patient names, or raw clinical payloads.
- Implements idempotent Cosmos DB writes for duplicate Event Grid delivery safety.
"""

from __future__ import annotations

import hashlib
import logging
import os
import re
from dataclasses import dataclass
from datetime import datetime, timezone
from io import BytesIO
from typing import Any
from urllib.parse import urlparse

import pydicom
from azure.core.exceptions import AzureError, HttpResponseError
from azure.cosmos import CosmosClient
from azure.cosmos.exceptions import CosmosHttpResponseError, CosmosResourceExistsError
from azure.identity import DefaultAzureCredential, ManagedIdentityCredential
from azure.storage.blob import BlobServiceClient
from pydicom.errors import InvalidDicomError

logger = logging.getLogger(__name__)

_TRANSIENT_HTTP_STATUSES = {408, 429, 500, 502, 503, 504}


class PermanentDicomProcessingError(ValueError):
    """Raised when a blob is permanently invalid (e.g., non-DICOM or missing UIDs)."""


@dataclass(frozen=True)
class PipelineConfig:
    """Runtime configuration loaded from Function App environment variables."""

    imaging_blob_endpoint: str
    cosmos_endpoint: str
    cosmos_database_name: str
    cosmos_container_name: str
    managed_identity_client_id: str | None
    allowed_containers: tuple[str, ...]

    @classmethod
    def from_env(cls) -> "PipelineConfig":
        raw_containers = os.environ.get("ALLOWED_SOURCE_CONTAINERS", "raw-imaging")
        allowed = tuple(c.strip() for c in raw_containers.split(",") if c.strip())
        return cls(
            imaging_blob_endpoint=os.environ["IMAGING_STORAGE_BLOB_ENDPOINT"].rstrip("/"),
            cosmos_endpoint=os.environ["COSMOS_ENDPOINT"].rstrip("/"),
            cosmos_database_name=os.environ.get("COSMOS_DATABASE_NAME", "MedicalImagingDB"),
            cosmos_container_name=os.environ.get("COSMOS_CONTAINER_NAME", "DicomMetadata"),
            managed_identity_client_id=os.environ.get("MANAGED_IDENTITY_CLIENT_ID") or None,
            allowed_containers=allowed,
        )


def build_credential(client_id: str | None):
    """Return ManagedIdentityCredential in Azure or DefaultAzureCredential locally."""
    if client_id:
        return ManagedIdentityCredential(client_id=client_id)
    return DefaultAzureCredential()


def parse_blob_url(blob_url: str) -> tuple[str, str]:
    """Extract (container_name, blob_name) from an Azure Blob HTTPS URL."""
    parsed = urlparse(blob_url)
    path = parsed.path.lstrip("/")
    if "/" not in path:
        raise PermanentDicomProcessingError("Blob URL does not include container and blob path.")
    container_name, blob_name = path.split("/", 1)
    if not container_name or not blob_name:
        raise PermanentDicomProcessingError("Invalid container or blob name in event URL.")
    return container_name, blob_name


def _sanitize_cosmos_id(raw_id: str) -> str:
    """Sanitize DICOM SOPInstanceUID into a Cosmos DB safe document id."""
    cleaned = re.sub(r"[^A-Za-z0-9._-]", "_", raw_id.strip())
    if not cleaned:
        raise PermanentDicomProcessingError("SOPInstanceUID is empty after sanitization.")
    return cleaned[:255]


def _normalize_dicom_date(raw_date: str | None) -> str:
    """Convert YYYYMMDD DICOM date string to YYYY-MM-DD when valid."""
    if not raw_date:
        return ""
    value = str(raw_date).strip()
    if len(value) == 8 and value.isdigit():
        return f"{value[0:4]}-{value[4:6]}-{value[6:8]}"
    return value


def extract_dicom_metadata(dicom_bytes: bytes, source_container: str, blob_name: str, etag: str) -> dict[str, Any]:
    """Read DICOM header tags (stop_before_pixels=True) and build a Cosmos DB JSON document."""
    if not dicom_bytes:
        raise PermanentDicomProcessingError("Uploaded blob is empty.")

    try:
        dataset = pydicom.dcmread(BytesIO(dicom_bytes), stop_before_pixels=True, force=False)
    except InvalidDicomError as exc:
        raise PermanentDicomProcessingError(f"Invalid DICOM payload: {type(exc).__name__}") from exc

    sop_uid = str(getattr(dataset, "SOPInstanceUID", "") or "").strip()
    study_uid = str(getattr(dataset, "StudyInstanceUID", "") or "").strip()
    series_uid = str(getattr(dataset, "SeriesInstanceUID", "") or "").strip()

    if not sop_uid or not study_uid or not series_uid:
        raise PermanentDicomProcessingError(
            "DICOM file missing mandatory UID(s): StudyInstanceUID, SeriesInstanceUID, or SOPInstanceUID."
        )

    synthetic_patient_id = str(getattr(dataset, "PatientID", "SYNTHETIC-UNKNOWN") or "SYNTHETIC-UNKNOWN").strip()
    raw_study_date = str(getattr(dataset, "StudyDate", "") or "").strip()
    modality = str(getattr(dataset, "Modality", "OT") or "OT").strip()

    doc_id = _sanitize_cosmos_id(sop_uid)
    now_iso = datetime.now(timezone.utc).isoformat()

    return {
        "id": doc_id,
        "PatientID": synthetic_patient_id,
        "StudyDate": _normalize_dicom_date(raw_study_date),
        "StudyDateRaw": raw_study_date,
        "Modality": modality,
        "StudyInstanceUID": study_uid,
        "SeriesInstanceUID": series_uid,
        "SOPInstanceUID": sop_uid,
        "sourceContainer": source_container,
        "blobName": blob_name,
        "blobETag": etag,
        "dataClassification": "Synthetic-Non-PHI",
        "lifecycleStatus": "Ingested-Hot",
        "ingestedAtUtc": now_iso,
    }


def _is_transient_error(exc: Exception) -> bool:
    if isinstance(exc, (HttpResponseError, CosmosHttpResponseError)):
        status = getattr(exc, "status_code", None)
        return status in _TRANSIENT_HTTP_STATUSES or status is None
    return isinstance(exc, AzureError)


def process_dicom_blob_event(
    event_id: str,
    event_type: str,
    blob_url: str,
    etag: str = "",
    config: PipelineConfig | None = None,
) -> dict[str, Any]:
    """Process a BlobCreated Event Grid event end-to-end using Managed Identity."""
    cfg = config or PipelineConfig.from_env()
    container_name, blob_name = parse_blob_url(blob_url)

    # Defense-in-depth against unintended containers or non-DICOM paths
    if container_name not in cfg.allowed_containers:
        logger.info(
            "Skipping blob event outside allowed containers.",
            extra={"event_id": event_id, "container": container_name, "event_type": event_type},
        )
        return {"status": "skipped", "reason": "container_not_in_scope", "eventId": event_id}

    if not blob_name.lower().endswith(".dcm"):
        logger.info(
            "Skipping non-DICOM object extension.",
            extra={"event_id": event_id, "container": container_name},
        )
        return {"status": "skipped", "reason": "non_dcm_extension", "eventId": event_id}

    credential = build_credential(cfg.managed_identity_client_id)
    blob_service = BlobServiceClient(account_url=cfg.imaging_blob_endpoint, credential=credential)
    blob_client = blob_service.get_blob_client(container=container_name, blob=blob_name)

    try:
        props = blob_client.get_blob_properties()
        existing_meta = dict(props.metadata or {})
        effective_etag = etag or str(getattr(props, "etag", "") or "")

        # Idempotent fast-path if exact blob ETag was already tagged by this pipeline
        if (
            existing_meta.get("dicom_processed") == "true"
            and existing_meta.get("dicom_processed_etag") == effective_etag
        ):
            logger.info(
                "Duplicate BlobCreated event skipped via blob metadata ETag check.",
                extra={"event_id": event_id, "container": container_name},
            )
            return {"status": "duplicate_skipped", "eventId": event_id, "container": container_name}

        dicom_bytes = blob_client.download_blob().readall()
        metadata_doc = extract_dicom_metadata(
            dicom_bytes=dicom_bytes,
            source_container=container_name,
            blob_name=blob_name,
            etag=effective_etag,
        )

        cosmos_client = CosmosClient(url=cfg.cosmos_endpoint, credential=credential)
        database = cosmos_client.get_database_client(cfg.cosmos_database_name)
        cosmos_container = database.get_container_client(cfg.cosmos_container_name)

        # Idempotent insert: create_item detects duplicate SOPInstanceUID+StudyInstanceUID
        duplicate_in_cosmos = False
        try:
            cosmos_container.create_item(body=metadata_doc)
        except CosmosResourceExistsError:
            duplicate_in_cosmos = True

        # Add non-PHI lifecycle metadata to the blob (never includes PatientID).
        # Note: SetBlobMetadata does NOT trigger Microsoft.Storage.BlobCreated events.
        updated_meta = {
            **existing_meta,
            "acquisition_date": metadata_doc["StudyDate"] or "unknown",
            "modality": metadata_doc["Modality"],
            "lifecycle_managed": "true",
            "dicom_processed": "true",
            "dicom_processed_etag": effective_etag,
        }
        blob_client.set_blob_metadata(updated_meta)

        uid_digest = hashlib.sha256(metadata_doc["SOPInstanceUID"].encode("utf-8")).hexdigest()[:12]
        logger.info(
            "DICOM metadata processed successfully. event_id=%s container=%s modality=%s study_date=%s sop_sha256=%s duplicate_cosmos=%s",
            event_id,
            container_name,
            metadata_doc["Modality"],
            metadata_doc["StudyDate"],
            uid_digest,
            duplicate_in_cosmos,
        )
        return {
            "status": "duplicate_updated" if duplicate_in_cosmos else "processed",
            "eventId": event_id,
            "container": container_name,
            "modality": metadata_doc["Modality"],
            "sopHash": uid_digest,
        }

    except PermanentDicomProcessingError as exc:
        logger.error(
            "Permanent DICOM validation failure (no retry). event_id=%s container=%s error=%s",
            event_id,
            container_name,
            str(exc),
        )
        return {"status": "invalid_dicom", "eventId": event_id, "error": str(exc)}
    except Exception as exc:
        if _is_transient_error(exc):
            logger.warning(
                "Transient Azure SDK error; propagating for Event Grid retry. event_id=%s container=%s error_type=%s",
                event_id,
                container_name,
                type(exc).__name__,
            )
            raise
        logger.error(
            "Unexpected processing error. event_id=%s container=%s error_type=%s",
            event_id,
            container_name,
            type(exc).__name__,
        )
        raise
