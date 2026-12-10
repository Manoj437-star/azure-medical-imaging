# Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale (POC)

End-to-end, production-inspired Proof of Concept (POC) implementing automated medical imaging lifecycle management, 7-year Container-Level WORM immutability, Legal Hold governance, ADLS Gen2 Hierarchical Namespace, RA-GRS geo-redundancy, DICOM metadata extraction (`pydicom`), Event Grid orchestration, Cosmos DB metadata cataloguing, and Azure Policy compliance.

> [!IMPORTANT]
> **POC vs. Production Compliance:** This repository implements technical controls aligned with HIPAA/HL7 FHIR security patterns using **synthetic, non-PHI DICOM data only**. It does not by itself confer HIPAA certification (which requires a signed Microsoft BAA, Private Endpoints/VNet isolation, Customer-Managed Keys, and formal compliance audits).

---

## 📚 Complete Professional Documentation Suite

A comprehensive 18-part technical documentation set is available in the [`docs/`](docs/) directory:

👉 **[Browse Full Documentation Index (`docs/README.md`)](docs/README.md)**

| # | Document | Scope |
|---|---|---|
| 01 | [Executive Summary](docs/01-Executive-Summary.md) | Business context, architectural highlights, and stakeholder outcomes |
| 02 | [Business Requirements](docs/02-Business-Requirements.md) | Functional & non-functional requirements, compliance controls, acceptance criteria |
| 03 | [Solution Architecture](docs/03-Solution-Architecture.md) | End-to-end architecture diagrams, component interactions, and data flows |
| 04 | [Azure Resource Inventory](docs/04-Azure-Resource-Inventory.md) | Complete inventory of all 29 Azure resources with verified parameters |
| 05 | [Blob Lifecycle Management](docs/05-Blob-Lifecycle-Management.md) | Tier progression (Hot → Cool → Cold → Archive), policy rules, ADLS Gen2 constraints |
| 06 | [WORM and Legal Hold](docs/06-WORM-and-Legal-Hold.md) | 2555d Unlocked retention, `case2026poc` Legal Hold, and compliance distinctions |
| 07 | [Security and Networking](docs/07-Security-and-Networking.md) | Network rules, VNet/subnet isolation, Managed Identity, and least-privilege RBAC |
| 08 | [Terraform Infrastructure](docs/08-Terraform-Infrastructure.md) | Infrastructure as Code structure, providers, modules, and state design |
| 09 | [DICOM Processing Workflow](docs/09-DICOM-Processing-Workflow.md) | Python Azure Function, `pydicom` parsing (`stop_before_pixels`), and idempotency |
| 10 | [Event Grid Integration](docs/10-EventGrid-Integration.md) | System Topic, `.dcm` subject filtering, delivery mechanics, two-step deploy pattern |
| 11 | [Cosmos DB Metadata Catalogue](docs/11-CosmosDB-Metadata-Catalogue.md) | Serverless NoSQL, `/StudyInstanceUID` partitioning, document schema, Entra auth |
| 12 | [Deployment Runbook](docs/12-Deployment-Runbook.md) | Step-by-step 7-phase runbook, E2E validation, and mandatory rollback commands |
| 13 | [Testing and Validation](docs/13-Testing-and-Validation.md) | Unit tests (6/6 PASS), Phase 3–6 checks, Phase 7 E2E suite (12-check validation) |
| 14 | [Troubleshooting Guide](docs/14-Troubleshooting-Guide.md) | Live error log (TS-001–TS-007 resolved), architecture pitfalls, diagnostic commands |
| 15 | [Disaster Recovery](docs/15-Disaster-Recovery.md) | RA-GRS secondary endpoints, soft delete, disaster scenarios, and RPO/RTO analysis |
| 16 | [Cost and Optimization](docs/16-Cost-and-Optimization.md) | POC cost breakdown (< $1.50/mo), 7-year lifecycle savings model, 5 PB cost model |
| 17 | [Production Readiness Gaps](docs/17-Production-Readiness-Gaps.md) | 22 prioritized gaps (P0/P1/P2) required before handling real patient PHI |
| 18 | [L2 DevOps Interview Guide](docs/18-L2-DevOps-Interview-Guide.md) | Comprehensive Q&A covering architecture, security, Terraform, Event Grid, DICOM |

---

## Current Configuration & Live Architecture

- **Primary Region (Region A):** `centralindia`
- **Secondary Paired Region (Region B):** `southindia` (`-secondary` read-only endpoints verified)
- **Resource Group:** `rg-medimg-poc-centralindia`
- **Imaging Storage Account:** `stmedimgpocimgixxbu9` (`Standard_RAGRS`, `StorageV2`, `is_hns_enabled = true`, TLS 1.2, default Action `Deny`)
- **Function Host Storage:** `stmedimgpocfndq0qhr` (`Standard_LRS`)
- **Function App:** `func-medimg-poc-dq0qhr` (Flex Consumption `FC1`, Python 3.11, VNet integrated)
- **User-Assigned Managed Identity:** `id-medimg-poc-func` (Entra ID auth across all services; 0 hardcoded secrets)
- **Cosmos DB Account:** `cosmos-medimg-poc-x7lz4j` (Serverless, Session consistency, `local_authentication_disabled = true`, VNet restricted)
- **Cosmos DB Database & Container:** `MedicalImagingDB` / `DicomMetadata` (partition key: `/StudyInstanceUID` v2)
- **Event Grid System Topic:** `evgt-medimg-poc`
- **Event Grid Subscription:** `evgs-dicom-created-raw-imaging` (Filters: `raw-imaging/*.dcm`, target: `DicomMetadataProcessor`)
- **Containers:** `raw-imaging`, `hot-archive`, `cold-archive`, `compliance-hold`, `rehydration-test`, `archive-demo`, `worm-poc` (all `PublicAccess: None`)
- **WORM & Legal Hold:** Unlocked 2555-day container-level time-based retention on `worm-poc` and `compliance-hold`; Legal Hold `case2026poc` on `compliance-hold`
- **Firewall Policy:** Default `Deny`, empty IP allowlist (`ipRules = []`), VNet service endpoints for Function App subnet (`snet-medimg-poc-func`)

---

## Project Status

| Phase | Scope | Status |
|---|---|---|
| Phase 1 | Architecture design & Azure CLI/RP/Paired Region validation | ✅ Complete |
| Phase 2 | Modular Terraform structure, providers (`azurerm 4.81.0`, `random 3.9.1`), `init`, `validate` | ✅ Complete |
| Phase 3 | Resource Group + ADLS Gen2 RA-GRS Storage + default Deny firewall + containers | ✅ Complete & Verified Live |
| Phase 4 | Containers (`hot-archive`, `cold-archive`, etc.) + Blob Lifecycle Management | ✅ Complete & Verified Live |
| Phase 5 | `worm-poc` container + Unlocked 2555d WORM + Legal Hold `case2026poc` | ✅ Complete & Verified Live |
| Phase 6 | UAMI + VNet/Subnet + Cosmos DB Serverless + Flex Consumption Function + Code Deploy | ✅ Complete & Verified Live |
| Phase 7 | Event Grid subscription + E2E Synthetic DICOM test + Idempotency + Full Rollback | ✅ Complete & Verified Live |

---

## E2E Validation Summary (Phase 7)

- **Synthetic DICOM Fixture:** `test-fixtures/synthetic-ct-study-001.dcm` (544 bytes, SHA-256 verified)
- **Upload & Event Trigger:** 2 consecutive uploads performed with login auth (`az storage blob upload --auth-mode login`)
- **Event Grid Delivery:** `PublishSuccessCount=4`, `MatchedEventCount=2`, `DeliverySuccessCount=2`, `DeliveryAttemptFailCount=0`
- **Function Processing:** `DicomMetadataProcessor` executed 2 times via Flex Consumption; extracted CT metadata and wrote blob tags
- **Cosmos DB Metadata:** Document created under `/StudyInstanceUID` partition; `DocumentCount: 0 -> 1`; second upload successfully handled via idempotency (`duplicate_updated`, `DocumentCount` stayed 1)
- **Mandatory Rollback:** Temporary workstation IP rule and container-scoped RBAC removed immediately; firewall verified at `defaultAction = Deny` and `ipRules = []`; Terraform confirmed `No changes`.

---

## Legacy Reference Documents

- [Architecture Design Notes](docs/architecture.md)
- [Live Deployment Log](docs/deployment.md)
- [Testing & Validation Report](docs/testing.md)
- [Troubleshooting & Error Log](docs/troubleshooting.md)
