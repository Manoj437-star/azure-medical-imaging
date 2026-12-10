# Documentation Index

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale
**Cloud:** Microsoft Azure | **Region:** centralindia
**Last Updated:** 2026-11-27 | **Phase:** 7 of 7 — Complete

---

> [!NOTE]
> This documentation set covers a Proof of Concept (POC) only. All test data is synthetic. This environment is **not approved for real patient data or PHI** until all P0 production readiness items in [17-Production-Readiness-Gaps.md](17-Production-Readiness-Gaps.md) are resolved.

---

## Phase Status

| Phase | Description | Status |
|---|---|---|
| Phase 1 | Repository and environment setup | ✅ Complete |
| Phase 2 | Terraform initialisation | ✅ Complete |
| Phase 3 | Core infrastructure (Storage, VNet, UAMI, Cosmos DB) | ✅ Complete |
| Phase 4 | Storage containers and lifecycle management | ✅ Complete |
| Phase 5 | WORM immutability and Legal Hold | ✅ Complete |
| Phase 6 | Function App infrastructure and code deployment | ✅ Complete |
| Phase 7 | Event Grid subscription, E2E test, rollback | ✅ Complete |

**Terraform resources:** 29 (confirmed `No changes` post Phase 7)
**E2E test result:** ✅ PASS (38/40 checks; 1 blocked by design; 1 not verifiable)

---

## Document Index

### Core Documentation

| # | Document | Description |
|---|---|---|
| 01 | [Executive Summary](01-Executive-Summary.md) | Business context, solution overview, key achievements, and stakeholder summary |
| 02 | [Business Requirements](02-Business-Requirements.md) | Functional and non-functional requirements, compliance constraints, and acceptance criteria |
| 03 | [Solution Architecture](03-Solution-Architecture.md) | Full architecture diagram, component interactions, data flow, and design decisions |
| 04 | [Azure Resource Inventory](04-Azure-Resource-Inventory.md) | Complete inventory of all 29 Azure resources with verified configurations |

### Storage and Data Management

| # | Document | Description |
|---|---|---|
| 05 | [Blob Lifecycle Management](05-Blob-Lifecycle-Management.md) | Tier progression rules, lifecycle policy configuration, ADLS Gen2 constraints |
| 06 | [WORM and Legal Hold](06-WORM-and-Legal-Hold.md) | Immutability policies, Legal Hold configuration, locked vs unlocked WORM distinction |
| 11 | [Cosmos DB Metadata Catalogue](11-CosmosDB-Metadata-Catalogue.md) | Cosmos account config, partition key strategy, document schema, idempotency design |

### Security and Infrastructure

| # | Document | Description |
|---|---|---|
| 07 | [Security and Networking](07-Security-and-Networking.md) | Firewall rules, VNet/subnet, RBAC assignments, identity design, PHI controls |
| 08 | [Terraform Infrastructure](08-Terraform-Infrastructure.md) | Terraform file structure, provider config, module design, state management |

### Integration and Processing

| # | Document | Description |
|---|---|---|
| 09 | [DICOM Processing Workflow](09-DICOM-Processing-Workflow.md) | Function code walkthrough, pydicom extraction, metadata writing, error handling |
| 10 | [Event Grid Integration](10-EventGrid-Integration.md) | System Topic config, subscription filters, delivery mechanics, two-step deployment pattern |

### Operations

| # | Document | Description |
|---|---|---|
| 12 | [Deployment Runbook](12-Deployment-Runbook.md) | Step-by-step deployment for all 7 phases; E2E test procedure; mandatory rollback |
| 13 | [Testing and Validation](13-Testing-and-Validation.md) | Unit tests (6/6), Phase 3–6 infra checks (18/18), Phase 7 E2E (12-check suite) |
| 14 | [Troubleshooting Guide](14-Troubleshooting-Guide.md) | 7 resolved issues (TS-001–TS-007), architecture pitfalls, diagnostic command reference |
| 15 | [Disaster Recovery](15-Disaster-Recovery.md) | RA-GRS replication, soft delete, DR scenarios, RPO/RTO estimates, DR gaps |

### Planning and Readiness

| # | Document | Description |
|---|---|---|
| 16 | [Cost and Optimization](16-Cost-and-Optimization.md) | POC cost breakdown (~\$0–1.47/mo), lifecycle savings model, production cost projection |
| 17 | [Production Readiness Gaps](17-Production-Readiness-Gaps.md) | 22 gaps with P0/P1/P2 priority; production upgrade path; POC achievements list |
| 18 | [L2 DevOps Interview Guide](18-L2-DevOps-Interview-Guide.md) | 7 categories of Q&A: architecture, security, Terraform, Event Grid, DICOM, operations |

---

## Quick Links

| Resource | Value |
|---|---|
| **Resource Group** | `rg-medimg-poc-centralindia` |
| **Imaging Storage** | `stmedimgpocimgixxbu9` |
| **Function App** | `func-medimg-poc-dq0qhr` |
| **Event Grid System Topic** | `evgt-medimg-poc` |
| **Event Grid Subscription** | `evgs-dicom-created-raw-imaging` |
| **Cosmos DB** | `cosmos-medimg-poc-x7lz4j` |
| **Azure Function** | `DicomMetadataProcessor` |
| **Subscription ID** | `634797e9-e825-4199-b9c1-40fc24dc3400` |
| **UAMI** | `id-medimg-poc-func` |
| **VNet** | `vnet-medimg-poc` (10.20.0.0/16) |
| **Subnet** | `snet-medimg-poc-func` (10.20.1.0/24) |

---

## Legacy Documentation

The following files existed before this documentation set and contain live deployment logs, test reports, and architectural sketches. They are preserved as primary sources.

| File | Contents |
|---|---|
| [architecture.md](architecture.md) | Original architecture design notes and pitfall reference |
| [deployment.md](deployment.md) | Live deployment log for all 7 phases (primary source for this doc set) |
| [testing.md](testing.md) | Phase 7 E2E testing report including Test 6.3 (full pass) |
| [troubleshooting.md](troubleshooting.md) | 7 troubleshooting issues TS-001–TS-007 (all resolved) |

---

## Synthetic DICOM Test Fixture

| Property | Value |
|---|---|
| **File** | `test-fixtures/synthetic-ct-study-001.dcm` |
| **Size** | 544 bytes |
| **SHA-256** | `4A2DE7BDA920FF4A60C266EDD82EA8250ABB4E38D3EE85BE2270A1EBC7FF8717` |
| **PatientID** | `SYNTHETIC-PATIENT-001` |
| **Modality** | CT |
| **Data classification** | Synthetic-Non-PHI |

---

*All 18 numbered documentation files are sourced from verified Terraform configuration, Python function source, Azure CLI outputs, and Phase 7 E2E test evidence. No facts are fabricated.*
