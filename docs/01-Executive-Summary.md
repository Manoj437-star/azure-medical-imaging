# 01 – Executive Summary

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale (POC)
**Date:** 2026-11-27 | **Status:** Phase 7 Complete – All Phases Verified Live
**Back to:** [docs/README.md](./README.md)

---

> [!IMPORTANT]
> **POC Scope:** This project uses **synthetic, non-PHI DICOM data only**. It demonstrates production-inspired technical controls but does not constitute HIPAA certification. Production compliance requires a signed Microsoft Business Associate Agreement (BAA), Private Endpoints, Customer-Managed Keys, and formal audits.

---

## 1. Business Problem

Healthcare organisations and radiology providers managing large-scale medical imaging archives face compounding challenges:

| Challenge | Impact |
|---|---|
| **Volume at scale** | 5PB+ DICOM images growing continuously; every study, series, and SOP instance must be retained |
| **Regulatory retention** | HIPAA mandates ≥6 years; many states and clinical workflows require 7+ years |
| **Retrieval SLA** | Radiologists and emergency clinicians require image access within **1 hour** – ruling out offline Archive tier |
| **Cost explosion** | Keeping all data in Hot Blob Storage costs approximately \$0.018–\$0.023/GB/month; at 5PB that is **\$90,000–\$115,000/month** in storage alone |
| **Compliance risk** | No immutability enforcement means images can be accidentally or maliciously deleted or modified |
| **Metadata silos** | DICOM files are opaque binary objects; finding images by study, modality, or date requires scanning every file |

---

## 2. Solution Overview

This POC implements a fully automated, event-driven, cloud-native medical imaging lifecycle management system on Microsoft Azure:

```mermaid
flowchart LR
    subgraph Ingest["Ingestion"]
        UP["Synthetic DICOM Upload\n(raw-imaging container)"]
    end

    subgraph Pipeline["Event-Driven Processing"]
        EG["Azure Event Grid\nBlobCreated → *.dcm filter"]
        FN["Azure Function\nDicomMetadataProcessor\n(Python 3.11 + pydicom)"]
        COSMOS["Cosmos DB\nMedicalImagingDB/DicomMetadata\n(JSON metadata catalogue)"]
    end

    subgraph Storage["ADLS Gen2 RA-GRS Storage"]
        HOT["Hot Tier\n0–180 days"]
        COOL["Cool Tier\n180–540 days"]
        COLD["Cold Tier\n540–2555 days"]
        DEL["Delete Eligible\n>2555 days"]
        WORM["WORM + Legal Hold\n(worm-poc, compliance-hold)"]
    end

    subgraph DR["Geo-Redundancy"]
        SEC["southindia\nRead-Only Secondary\n(RA-GRS)"]
    end

    UP -->|"BlobCreated event"| EG
    EG -->|"Delivers event"| FN
    FN -->|"pydicom extraction\nManaged Identity"| COSMOS
    FN -->|"Sets blob metadata\n(dicom_processed=true)"| UP
    HOT -->|"180 days"| COOL
    COOL -->|"540 days"| COLD
    COLD -->|"2555 days"| DEL
    HOT -.->|"RA-GRS replication"| SEC
    WORM -.->|"Blocks delete/modify"| HOT
```

**Key pillars:**

| Pillar | Implementation |
|---|---|
| **Automated cost tiering** | Lifecycle Management: Hot (0–6m) → Cool (6–18m) → Cold (18m–7yr) → Delete (>7yr) |
| **Immutability & compliance** | Container-level WORM (2555 days) + Legal Hold `case2026poc` on `compliance-hold` |
| **Event-driven metadata** | Event Grid `BlobCreated` → `DicomMetadataProcessor` → `pydicom` → Cosmos DB |
| **Zero-secret security** | User-Assigned Managed Identity; `default_action=Deny` storage firewall; Cosmos DB Entra-only |
| **Infrastructure as Code** | 100% Terraform (`azurerm ~> 4.0`) – all 29 resources managed, versioned, repeatable |
| **Geo-redundancy** | RA-GRS: `centralindia` primary ↔ `southindia` read-only secondary |

---

## 3. Key Architectural Decisions

| Decision | Chosen | Alternative Rejected | Reason |
|---|---|---|---|
| Storage type | ADLS Gen2 HNS | Regular Blob Storage | HNS enables directory-level operations aligned with DICOM hierarchy (Study/Series/SOP) |
| WORM type | Container-Level | Version-Level (immutableStorageWithVersioning) | Version-Level is **incompatible** with HNS/ADLS Gen2 |
| Long-term tier | **Cold** (online) | Archive (offline) | Archive takes up to 15 hrs to rehydrate; Cold is online with <1hr retrieval SLA |
| Function hosting | Flex Consumption (FC1) | Classic Consumption (Y1) | FC1 supports passwordless managed identity storage auth + VNet integration |
| Metadata store | Cosmos DB Serverless | Azure Table Storage / SQL | Native JSON aligns with DICOM/HL7 FHIR; near-\$0 idle cost; Entra RBAC |
| Terraform provider | `azurerm ~> 4.0` | Bicep / ARM | Declarative IaC with state management; team familiarity |

---

## 4. Achieved Outcomes

All 7 phases are **complete and verified live** in Azure subscription `634797e9-e825-4199-b9c1-40fc24dc3400`, region `centralindia`.

| Phase | Scope | Status |
|---|---|---|
| Phase 1 | Architecture design + Azure CLI/RP/paired-region validation | ✅ Complete |
| Phase 2 | Modular Terraform scaffolding, providers, fmt/init/validate | ✅ Complete |
| Phase 3 | Resource Group + ADLS Gen2 RA-GRS + firewall `Deny` + 3 containers | ✅ Verified Live |
| Phase 4 | +3 containers + Blob Lifecycle Management (180/540/2555 days) | ✅ Verified Live |
| Phase 5 | `worm-poc` + Unlocked WORM (2555d) on 2 containers + Legal Hold `case2026poc` | ✅ Control-Plane Verified |
| Phase 6 | UAMI + VNet + Cosmos DB + Flex Consumption + Event Grid System Topic + Code Deploy | ✅ Verified Live |
| Phase 7 | Event Grid subscription + E2E pipeline test (synthetic DICOM) + rollback | ✅ Full E2E PASS |

**Current Terraform state:** `No changes. Your infrastructure matches the configuration.` (29 resources)

### Phase 7 E2E Pipeline – Verified Metrics (2026-11-27)

| Metric | Value | Source |
|---|---|---|
| Blob uploaded | `synthetic-ct-study-001.dcm` (544 bytes) | Azure Storage ARM |
| Event Grid published | 4 events | `PublishSuccessCount` metric |
| Events matched + delivered | 2 each | `MatchedEventCount` / `DeliverySuccessCount` |
| Delivery failures | 0 | `DeliveryAttemptFailCount` |
| Function executions | 2 (`OnDemandFunctionExecutionCount`) | Azure Monitor PT1M |
| Cosmos documents created | 1 (idempotency confirmed: stayed at 1 after 2 uploads) | `DocumentCount` metric |
| Blob metadata written | `dicom_processed=true`, `modality=CT`, `acquisition_date=2026-11-27` | `az storage blob metadata show` |
| Temporary access rollback | Firewall IP removed, RBAC deleted | Verified post-test |

---

## 5. POC vs. Production Distinction

| Aspect | This POC | Production Requirement |
|---|---|---|
| Data | Synthetic non-PHI DICOM only (`SYNTHETIC-PATIENT-001`) | Real patient DICOM (PHI) |
| WORM state | **Unlocked** (admin can modify) | **Locked** (irreversible; required for HIPAA) |
| Network isolation | Service Endpoints + VNet | Private Endpoints (no public exposure) |
| Encryption keys | Microsoft-managed | Customer-Managed Keys (CMK) in Azure Key Vault |
| Threat detection | None | Microsoft Defender for Storage |
| Compliance | Not certified | Signed Microsoft BAA + formal audit required |
| Terraform state | Local file | Remote backend (Azure Storage + state locking) |
| Observability | Azure Monitor metrics only | Application Insights + diagnostic settings + Log Analytics |

---

*For detailed coverage of each pillar, navigate the [documentation index](./README.md).*
