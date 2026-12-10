"""Azure Functions v2 entrypoints for Medical Imaging Lifecycle POC."""

from __future__ import annotations

import logging

import azure.functions as func

from dicom_processor import process_dicom_blob_event

app = func.FunctionApp()
logger = logging.getLogger(__name__)


@app.function_name(name="DicomMetadataProcessor")
@app.event_grid_trigger(arg_name="event")
def dicom_metadata_processor(event: func.EventGridEvent) -> None:
    """Handle Microsoft.Storage.BlobCreated events for synthetic DICOM files."""
    event_id = event.id
    event_type = event.event_type
    payload = event.get_json() or {}
    blob_url = payload.get("url", "")
    etag = payload.get("eTag", "")

    if not blob_url:
        logger.error("Received Event Grid event without blob url. event_id=%s", event_id)
        return

    process_dicom_blob_event(
        event_id=event_id,
        event_type=event_type,
        blob_url=blob_url,
        etag=etag,
    )
