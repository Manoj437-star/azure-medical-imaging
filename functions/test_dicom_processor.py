"""Isolated unit tests for DICOM metadata extraction, idempotency, and log privacy."""

from __future__ import annotations

import logging
import unittest
from io import BytesIO
from unittest.mock import MagicMock, patch

import pydicom
from azure.cosmos.exceptions import CosmosResourceExistsError
from pydicom.dataset import FileDataset, FileMetaDataset
from pydicom.uid import ExplicitVRLittleEndian, SecondaryCaptureImageStorage

from dicom_processor import (
    PermanentDicomProcessingError,
    PipelineConfig,
    extract_dicom_metadata,
    parse_blob_url,
    process_dicom_blob_event,
)


def build_synthetic_dicom_bytes(
    patient_id: str = "SYNTH-PAT-0001",
    study_date: str = "20261127",
    modality: str = "CT",
    study_uid: str = "1.2.826.0.1.3680043.8.498.1001",
    series_uid: str = "1.2.826.0.1.3680043.8.498.2001",
    sop_uid: str = "1.2.826.0.1.3680043.8.498.3001",
) -> bytes:
    """Construct a valid synthetic DICOM file in memory (zero real patient data)."""
    file_meta = FileMetaDataset()
    file_meta.MediaStorageSOPClassUID = SecondaryCaptureImageStorage
    file_meta.MediaStorageSOPInstanceUID = sop_uid
    file_meta.TransferSyntaxUID = ExplicitVRLittleEndian
    file_meta.ImplementationClassUID = "1.2.826.0.1.3680043.8.498.1"

    ds = FileDataset("synthetic.dcm", {}, file_meta=file_meta, preamble=b"\0" * 128)
    ds.PatientID = patient_id
    ds.StudyDate = study_date
    ds.Modality = modality
    ds.StudyInstanceUID = study_uid
    ds.SeriesInstanceUID = series_uid
    ds.SOPInstanceUID = sop_uid
    ds.SOPClassUID = SecondaryCaptureImageStorage

    buf = BytesIO()
    pydicom.dcmwrite(buf, ds, enforce_file_format=True)
    return buf.getvalue()


class TestDicomProcessor(unittest.TestCase):
    def setUp(self) -> None:
        self.config = PipelineConfig(
            imaging_blob_endpoint="https://example.blob.core.windows.net",
            cosmos_endpoint="https://example.documents.azure.com:443",
            cosmos_database_name="MedicalImagingDB",
            cosmos_container_name="DicomMetadata",
            managed_identity_client_id="00000000-0000-0000-0000-000000000000",
            allowed_containers=("raw-imaging",),
        )

    def test_parse_blob_url(self) -> None:
        container, blob = parse_blob_url(
            "https://stmedimgpocimgixxbu9.blob.core.windows.net/raw-imaging/2026/11/study01.dcm"
        )
        self.assertEqual(container, "raw-imaging")
        self.assertEqual(blob, "2026/11/study01.dcm")

    def test_extract_synthetic_dicom_metadata(self) -> None:
        raw = build_synthetic_dicom_bytes()
        doc = extract_dicom_metadata(raw, "raw-imaging", "study01.dcm", '"0x8D1"')
        self.assertEqual(doc["PatientID"], "SYNTH-PAT-0001")
        self.assertEqual(doc["StudyDate"], "2026-11-27")
        self.assertEqual(doc["Modality"], "CT")
        self.assertEqual(doc["StudyInstanceUID"], "1.2.826.0.1.3680043.8.498.1001")
        self.assertEqual(doc["SeriesInstanceUID"], "1.2.826.0.1.3680043.8.498.2001")
        self.assertEqual(doc["SOPInstanceUID"], "1.2.826.0.1.3680043.8.498.3001")
        self.assertEqual(doc["id"], "1.2.826.0.1.3680043.8.498.3001")
        self.assertEqual(doc["dataClassification"], "Synthetic-Non-PHI")

    def test_invalid_dicom_raises_permanent_error(self) -> None:
        with self.assertRaises(PermanentDicomProcessingError):
            extract_dicom_metadata(b"not-a-dicom-file", "raw-imaging", "bad.dcm", '"0x1"')

    @patch("dicom_processor.CosmosClient")
    @patch("dicom_processor.BlobServiceClient")
    def test_end_to_end_mocked_no_patient_id_in_logs(self, mock_blob_cls, mock_cosmos_cls) -> None:
        raw = build_synthetic_dicom_bytes(patient_id="SYNTH-SECRET-ID-999")
        blob_client = MagicMock()
        blob_client.get_blob_properties.return_value = MagicMock(metadata={}, etag='"etag-1"')
        blob_client.download_blob.return_value.readall.return_value = raw
        mock_blob_cls.return_value.get_blob_client.return_value = blob_client

        cosmos_container = MagicMock()
        mock_cosmos_cls.return_value.get_database_client.return_value.get_container_client.return_value = (
            cosmos_container
        )

        with self.assertLogs("dicom_processor", level=logging.INFO) as captured:
            res = process_dicom_blob_event(
                event_id="evt-1",
                event_type="Microsoft.Storage.BlobCreated",
                blob_url="https://example.blob.core.windows.net/raw-imaging/study01.dcm",
                etag='"etag-1"',
                config=self.config,
            )

        self.assertEqual(res["status"], "processed")
        cosmos_container.create_item.assert_called_once()
        blob_client.set_blob_metadata.assert_called_once()
        metadata_written = blob_client.set_blob_metadata.call_args[0][0]
        self.assertNotIn("PatientID", metadata_written)
        self.assertEqual(metadata_written["dicom_processed"], "true")

        joined_logs = "\n".join(captured.output)
        self.assertNotIn("SYNTH-SECRET-ID-999", joined_logs)

    @patch("dicom_processor.CosmosClient")
    @patch("dicom_processor.BlobServiceClient")
    def test_duplicate_etag_skips_reprocessing(self, mock_blob_cls, mock_cosmos_cls) -> None:
        blob_client = MagicMock()
        blob_client.get_blob_properties.return_value = MagicMock(
            metadata={"dicom_processed": "true", "dicom_processed_etag": '"etag-1"'},
            etag='"etag-1"',
        )
        mock_blob_cls.return_value.get_blob_client.return_value = blob_client

        res = process_dicom_blob_event(
            event_id="evt-dup",
            event_type="Microsoft.Storage.BlobCreated",
            blob_url="https://example.blob.core.windows.net/raw-imaging/study01.dcm",
            etag='"etag-1"',
            config=self.config,
        )
        self.assertEqual(res["status"], "duplicate_skipped")
        mock_cosmos_cls.assert_not_called()

    @patch("dicom_processor.CosmosClient")
    @patch("dicom_processor.BlobServiceClient")
    def test_duplicate_cosmos_item_handled_idempotently(self, mock_blob_cls, mock_cosmos_cls) -> None:
        raw = build_synthetic_dicom_bytes()
        blob_client = MagicMock()
        blob_client.get_blob_properties.return_value = MagicMock(metadata={}, etag='"etag-2"')
        blob_client.download_blob.return_value.readall.return_value = raw
        mock_blob_cls.return_value.get_blob_client.return_value = blob_client

        cosmos_container = MagicMock()
        cosmos_container.create_item.side_effect = CosmosResourceExistsError(status_code=409, message="Exists")
        mock_cosmos_cls.return_value.get_database_client.return_value.get_container_client.return_value = (
            cosmos_container
        )

        res = process_dicom_blob_event(
            event_id="evt-2",
            event_type="Microsoft.Storage.BlobCreated",
            blob_url="https://example.blob.core.windows.net/raw-imaging/study01.dcm",
            etag='"etag-2"',
            config=self.config,
        )
        self.assertEqual(res["status"], "duplicate_updated")


if __name__ == "__main__":
    unittest.main(verbosity=2)
