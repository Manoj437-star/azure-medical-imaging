# 17 – Production Readiness Gaps

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale
**Date:** 2026-11-27
**Status:** POC complete — not production-ready
**Index:** [← docs/README.md](README.md)

---

> [!WARNING]
> This POC uses **synthetic data only**. It is not approved for use with real patient data or Protected Health Information (PHI). Do not connect real DICOM sources to this environment without completing the P0 production readiness items listed below.

---

## Table of Contents

1. [POC Achievements](#1-poc-achievements)
2. [Production Readiness Gaps](#2-production-readiness-gaps)
3. [Recommended Production Upgrade Path](#3-recommended-production-upgrade-path)
4. [Not Tested in This POC](#4-not-tested-in-this-poc)

---

## 1. POC Achievements

The following capabilities have been successfully demonstrated with verified Azure resources and E2E testing.

| # | Achievement | Evidence |
|---|---|---|
| 1 | ADLS Gen2 storage account with TLS 1.2 and default-deny firewall | Terraform state; `az storage account show` verified |
| 2 | 7 blob containers with zero public access | `az storage container list` verified |
| 3 | Container-level WORM (Unlocked, 2555 days) on `worm-poc` and `compliance-hold` | `az storage container immutability-policy show` verified |
| 4 | Legal Hold on `compliance-hold` (`case2026poc`) | `az storage container legal-hold show` verified |
| 5 | Blob lifecycle management (Hot → Cool → Cold → Archive → Delete) | Terraform lifecycle.tf; policy visible in portal |
| 6 | VNet isolation with Service Endpoints (Microsoft.Storage + Microsoft.AzureCosmosDB) | Terraform network.tf; subnet delegation verified |
| 7 | User-Assigned Managed Identity (UAMI) for all Function-to-Azure auth | `id-medimg-poc-func`; no secrets in code or config |
| 8 | Cosmos DB with Entra-only auth (`local_authentication_disabled = true`) | Terraform cosmosdb.tf; `az cosmosdb show` verified |
| 9 | Cosmos DB Built-in Data Contributor RBAC on UAMI | Terraform identity.tf; RBAC assignment verified |
| 10 | Azure Function (Python 3.11, Flex Consumption FC1) | `func-medimg-poc-dq0qhr`; `DicomMetadataProcessor` registered |
| 11 | Event Grid System Topic on imaging storage account | `evgt-medimg-poc` verified |
| 12 | Event Grid subscription with `.dcm` subject filter | `evgs-dicom-created-raw-imaging`; subject filter verified |
| 13 | DICOM metadata extraction via pydicom (`stop_before_pixels=True`) | Unit tests 6/6; E2E metadata confirmed in blob tags |
| 14 | Cosmos DB document creation on DICOM upload | `DocumentCount: 0→1` confirmed via Azure Monitor metrics |
| 15 | Two-layer idempotency (ETag + Cosmos upsert) | Upload 2 → `duplicate_updated`; `DocumentCount` stayed at 1 |
| 16 | No PHI in logs (PatientID stored in Cosmos only) | Code review of `function_app.py` and `dicom_processor.py` |
| 17 | Terraform Infrastructure as Code (29 resources, `No changes`) | `terraform plan -no-color` = `No changes` post Phase 7 |
| 18 | RA-GRS geo-redundancy with verified secondary endpoints | `-secondary` endpoints verified as `available` |
| 19 | Blob soft delete (7 days) | Terraform storage.tf; `blob_soft_delete_days = 7` |
| 20 | Full rollback of temporary access (firewall + RBAC) | `defaultAction=Deny`, `ipRules=[]`, RBAC scope query = empty |

---

## 2. Production Readiness Gaps

### Priority Legend
- **P0** — Must be resolved before handling real patient data
- **P1** — Required for production SLA and operations
- **P2** — Recommended for production hardening

| # | Gap | Current State | Production Requirement | Priority |
|---|---|---|---|---|
| 1 | **Application Insights / observability** | No Application Insights deployed; Flex Consumption SCM returns 404 | Deploy Application Insights workspace; link to Function App; structured logging with correlation IDs | P0 |
| 2 | **Private Endpoints** | Service Endpoints (network path is not exclusive to this VNet) | Private Endpoints for Storage and Cosmos DB; remove Service Endpoints | P0 |
| 3 | **Shared access key enabled** | `shared_access_key_enabled = true` on `stmedimgpocimgixxbu9` | Disable (`shared_access_key_enabled = false`); all access via Entra ID only | P0 |
| 4 | **Customer-Managed Key (CMK)** | Microsoft-managed encryption keys | CMK in Azure Key Vault for Storage and Cosmos DB encryption at rest | P0 |
| 5 | **Microsoft Defender for Storage** | ❌ Not enabled | Enable Defender for Storage; configure malware scanning on upload | P0 |
| 6 | **Locked WORM** | WORM policies are Unlocked (`worm_lock_policies = false`) | Lock WORM policies after compliance validation — but only on isolated containers; never lock the entire imaging container | P0 |
| 7 | **Business Associate Agreement (BAA)** | Not signed for this POC | Sign BAA with Microsoft before processing real patient data (PHI) | P0 |
| 8 | **Diagnostic settings** | No diagnostic settings on any resource | Configure diagnostic settings for Storage, Cosmos, Function, Event Grid → Log Analytics workspace | P0 |
| 9 | **Remote Terraform state** | Local `terraform.tfstate` on disk | Remote backend in Azure Storage with state locking (`azurerm` backend) | P0 |
| 10 | **Dead-letter queue for Event Grid** | ❌ Not configured — failed events dropped after 5 attempts | Configure dead-letter storage container + alert on `DeadLetteredCount > 0` | P1 |
| 11 | **Cosmos DB geo-replication** | Single region (centralindia) | Multi-region write with auto-failover; switch from Serverless to Provisioned | P1 |
| 12 | **Azure Policy assignments** | No Policy live on resource group | Assign built-in policies: require TLS1.2, deny public blob access, enforce CMK, require tags | P1 |
| 13 | **Azure Monitor workbook** | ❌ Not deployed | Deploy DICOM pipeline monitoring workbook: ingestion rate, function errors, Cosmos write rate | P1 |
| 14 | **Logic Apps / alerting notifications** | ❌ Not deployed | Alert on function failures, Event Grid dead-letter, storage firewall changes | P1 |
| 15 | **Azure Cost Management alert** | ❌ Not configured | Budget alert at defined threshold; tag-based cost attribution | P1 |
| 16 | **Cosmos DB PITR** | Not configured (Serverless) | Enable Point-in-Time Restore on Provisioned Throughput account | P1 |
| 17 | **Disaster recovery testing** | No DR drill performed | Quarterly DR drill with documented RTO/RPO measurement | P2 |
| 18 | **Load / volume testing** | Not performed | Load test at 10×, 100× synthetic DICOM volume to characterise Flex Consumption scale behaviour | P2 |
| 19 | **WORM data-plane delete prevention test** | Test 5.3 not executed | Upload to `worm-poc`, attempt delete within immutability period, confirm rejection | P2 |
| 20 | **Rehydration Function** | Not implemented | Implement automated Archive → Cool rehydration triggered by access request | P2 |
| 21 | **Function App deployment slots** | Not configured | Use staging slot for zero-downtime code deployments | P2 |
| 22 | **Managed certificate / custom domain** | Using default `.azurewebsites.net` | Custom domain with managed TLS certificate via Azure Front Door or App Service | P2 |

---

## 3. Recommended Production Upgrade Path

Work through gaps in priority order. The following sequence minimises risk while enabling production readiness incrementally.

```mermaid
flowchart TD
    A["Start: POC Complete"] --> B["P0 — Observability\nDeploy App Insights\nEnable diagnostic settings"]
    B --> C["P0 — Network isolation\nPrivate Endpoints for Storage + Cosmos\nDisable Service Endpoints"]
    C --> D["P0 — Key management\nDisable shared access keys\nDeploy Key Vault + CMK"]
    D --> E["P0 — Security baseline\nEnable Defender for Storage\nRemote Terraform state backend"]
    E --> F["P0 — Compliance\nSign BAA with Microsoft\nLock WORM on validated containers"]
    F --> G["P1 — Reliability\nCosmos geo-replication\nEvent Grid dead-letter\nAzure Monitor alerts"]
    G --> H["P1 — Governance\nAzure Policy assignments\nCost Management budget\nMonitoring workbook"]
    H --> I["P2 — Operational maturity\nLoad testing\nDR drill\nFunction deployment slots"]
    I --> J["Production Ready"]

    style A fill:#fef9c3,stroke:#ca8a04
    style J fill:#dcfce7,stroke:#16a34a
```

---

## 4. Not Tested in This POC

The following items are known gaps where no test evidence was collected.

| Item | Reason |
|---|---|
| WORM data-plane delete prevention (Test 5.3) | Deferred — timing-sensitive; requires upload and wait within immutability period |
| Logic Apps notification end-to-end | Logic App not deployed |
| Azure Monitor workbook rendering | Workbook not deployed |
| Archive rehydration workflow | Rehydration function not implemented |
| Load / volume testing | No load testing framework; Flex Consumption behaviour at scale not characterised |
| Defender for Storage malware alert | Defender not enabled |
| Cross-region failover | HNS account does not support customer-initiated failover |
| CMK encryption validation | CMK not configured |
| Azure Policy compliance scan | No Policy assignments live |

> [!IMPORTANT]
> The absence of WORM data-plane delete prevention testing means the immutability enforcement has not been validated end-to-end. The WORM policy configuration is verified as correct (2555-day Unlocked), but the enforcement behaviour (rejection of delete operations within the immutability period) has not been confirmed with an actual delete attempt. This test must be completed before the WORM configuration is used in a compliance context.

---

*All gaps identified from verified POC state, Terraform source, and Azure documentation. No production environment data referenced.*
