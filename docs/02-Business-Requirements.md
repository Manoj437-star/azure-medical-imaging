# 02 – Business Requirements

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale (POC)
**Date:** 2026-11-27
**Back to:** [docs/README.md](./README.md)

---

> [!NOTE]
> This document describes the **conceptual production scenario** that motivates the POC design. The actual POC workload is <1 GB of synthetic non-PHI DICOM data. All scale figures (5PB, petabytes, millions of studies) represent the target production environment, not the deployed POC.

---

## 1. Business Scenario

A large hospital network, regional health system, or independent radiology provider accumulates DICOM medical imaging data continuously:

- **Modalities:** CT, MRI, X-Ray, Ultrasound, PET, Nuclear Medicine
- **Volume:** 5 petabytes (5PB) current; growing at 20–40% annually
- **Studies per year:** Millions of new studies; each study contains multiple series and hundreds of SOP instances
- **Retention horizon:** Regulatory and clinical need to retain images for 7+ years
- **Active users:** Radiologists, clinicians, PACS systems, AI/ML pipelines

---

## 2. Requirements by Category

### 2.1 Functional Requirements

| ID | Requirement | Implementation in POC | Terraform Resource | Status |
|---|---|---|---|---|
| FR-01 | Ingest DICOM files from PACS or upload workflows | `raw-imaging` container (ADLS Gen2 HNS) | `azurerm_storage_container` | ✅ Verified |
| FR-02 | Extract DICOM header metadata without scanning pixel data | `pydicom.dcmread(stop_before_pixels=True)` | Azure Function + pydicom | ✅ Verified |
| FR-03 | Persist metadata as searchable JSON catalogue | Cosmos DB `DicomMetadata` container | `azurerm_cosmosdb_sql_container` | ✅ Verified |
| FR-04 | Automatically tier images to lower-cost storage over time | Blob Lifecycle Management (Hot→Cool→Cold→Delete) | `azurerm_storage_management_policy` | ✅ Verified |
| FR-05 | Prevent deletion/modification of retained images | Container-level WORM 2555-day retention | `azurerm_storage_container_immutability_policy` | ✅ Control-Plane Verified |
| FR-06 | Support litigation hold (legal hold) on specific containers | Container Legal Hold `case2026poc` | `terraform_data` + `az storage container legal-hold` | ✅ Verified |
| FR-07 | Trigger processing pipeline automatically on DICOM upload | Event Grid `BlobCreated` → `DicomMetadataProcessor` | `azurerm_eventgrid_system_topic_event_subscription` | ✅ Verified |
| FR-08 | Retrieve any image within 1 hour SLA | Cold tier (online, millisecond access) used instead of Archive | Lifecycle policy (no Archive rule) | ✅ Designed |
| FR-09 | Geo-redundant storage for disaster recovery | RA-GRS: centralindia ↔ southindia | `account_replication_type = "RAGRS"` | ✅ Verified |

### 2.2 Non-Functional Requirements

| ID | Requirement | Target | POC Implementation |
|---|---|---|---|
| NFR-01 | Retrieval latency | < 1 hour for any retained image | Cold tier (online); Archive excluded |
| NFR-02 | Storage durability | ≥ 11 nines (99.999999999%) | Azure Standard_RAGRS provides 16 nines object durability |
| NFR-03 | Availability | ≥ 99.9% read; ≥ 99.99% write | RAGRS primary + read-only secondary endpoint |
| NFR-04 | Pipeline latency | < 60 seconds from upload to metadata indexed | Event Grid delivery typically <30s; function cold start <10s on Flex Consumption |
| NFR-05 | Idempotency | Duplicate events must not create duplicate records | Two-layer idempotency (blob ETag check + `CosmosResourceExistsError`) |
| NFR-06 | Infrastructure repeatability | Full environment deployable from code | 100% Terraform IaC (29 resources) |

### 2.3 Compliance Requirements

| ID | Requirement | Regulatory Basis | POC Implementation | Production Gap |
|---|---|---|---|---|
| CR-01 | 7-year minimum data retention | HIPAA / State law | WORM 2555-day retention (Unlocked) | Must be **Locked** in production |
| CR-02 | Immutable retention (tamper-proof) | HIPAA § 164.312(c)(2) | Container-Level WORM (Unlocked) | Locked WORM required; sign BAA |
| CR-03 | Litigation hold capability | Legal/e-discovery | Container Legal Hold (`case2026poc`) | Operational governance process needed |
| CR-04 | No PHI in logs | HIPAA Privacy Rule | PatientID never logged; `Synthetic-Non-PHI` classification | Log audit required in production |
| CR-05 | Access control | HIPAA § 164.312(a) | RBAC least-privilege + Managed Identity + network `Deny` default | Private Endpoints, Defender for Storage in production |
| CR-06 | Audit trail | HIPAA § 164.312(b) | Blob metadata (`dicom_processed`, ETag) + Cosmos ingestion log | Diagnostic settings + Log Analytics required |
| CR-07 | Encryption at rest | HIPAA § 164.312(a)(2)(iv) | Azure Storage default encryption (Microsoft-managed keys) | CMK in Key Vault for production |
| CR-08 | Encryption in transit | HIPAA § 164.312(e)(2)(ii) | TLS 1.2 minimum; HTTPS-only enforced | Same controls |

> [!WARNING]
> **HIPAA Certification Gap:** This POC does NOT satisfy all HIPAA Technical Safeguards for a production deployment. Required additions: signed Microsoft BAA, Private Endpoints, Customer-Managed Keys (CMK), Microsoft Defender for Storage, formal risk analysis, and policy enforcement via Azure Policy.

### 2.4 Operational Requirements

| ID | Requirement | Implementation |
|---|---|---|
| OR-01 | Infrastructure managed as code | Terraform `azurerm ~> 4.0` with modular structure |
| OR-02 | Zero-secret authentication | User-Assigned Managed Identity; no connection strings or API keys |
| OR-03 | Cost visibility | Resource tagging (`CostCenter=healthcare-imaging-poc`); Cosmos DB Serverless for near-zero idle cost |
| OR-04 | Repeatable deployment | `terraform plan` / `terraform apply` workflow; `No changes` drift detection after each phase |
| OR-05 | Test-driven quality | 6 unit tests covering metadata extraction, idempotency, PHI-in-logs verification |

---

## 3. Data Retention Matrix

| Age | Tier | Rule | WORM Override |
|---|---|---|---|
| 0 – 180 days (0–6 months) | **Hot** | Initial ingestion | Container retention active where configured |
| 181 – 540 days (6–18 months) | **Cool** | `tierToCool` after 180 days since modification | Protects against overwrite/delete |
| 541 – 2555 days (18 months – 7 years) | **Cold** | `tierToCold` after 540 days since modification | Protects against overwrite/delete |
| > 2555 days (> 7 years) | **Delete eligible** | `delete` after 2555 days since modification | **Blocked** if WORM retention active OR Legal Hold active |

> [!NOTE]
> **Calendar-year approximations:** `180`, `540`, and `2555` days are POC approximations. Production policies that must guarantee full 7-calendar-year retention (accounting for leap years) typically use `2557`–`2560` days. The `daysAfterModificationGreaterThan` date basis means blob metadata updates reset the counter; production may prefer `daysAfterCreationGreaterThan`.

---

## 4. Retrieval SLA Justification (Cold vs. Archive)

The business requires medical images to be accessible within **1 hour** for clinical use.

| Tier | Access Pattern | First-Byte Latency | Rehydration Time | Monthly Cost (est.) |
|---|---|---|---|---|
| **Hot** | Online | Milliseconds | None | \$0.018–\$0.023/GB |
| **Cool** | Online | Milliseconds | None | ~\$0.010/GB |
| **Cold** | Online | Milliseconds | None | ~\$0.004/GB |
| **Archive** | Offline | — | Standard: **up to 15 hours**; High Priority: **up to 1 hour** (for <10 GB) | ~\$0.001/GB + retrieval fee |

**Decision:** Cold tier is used for long-term retention (18m–7yr). Archive tier is **excluded from the production lifecycle policy** but demonstrated in the isolated `archive-demo` container. High Priority Archive rehydration still cannot guarantee <1hr for objects >10 GB and costs significantly more per GB.

---

## 5. POC vs. Production Scale

| Dimension | This POC | Conceptual Production Target |
|---|---|---|
| Data volume | < 1 GB synthetic DICOM | 5 PB+ real DICOM |
| DICOM files | 1 synthetic CT study | Millions of studies |
| Containers | 7 private containers | Scaled container strategy |
| Throughput | Demonstration only | Thousands of uploads/hour |
| WORM state | Unlocked (modifiable) | **Locked** (irreversible) |
| Compliance | Not certified | Formal HIPAA/HITRUST audit |
| Terraform state | Local file | Remote Azure Storage backend |
| Network | Service Endpoints | Private Endpoints |
| Monitoring | Azure Monitor metrics | App Insights + Log Analytics + dashboards |

---

*Next: [03 – Solution Architecture](./03-Solution-Architecture.md)*
