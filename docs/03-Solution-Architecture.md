# 03 – Solution Architecture

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale (POC)
**Date:** 2026-11-27
**Back to:** [docs/README.md](./README.md)

---

## 1. Architecture Principles

| Principle | Implementation |
|---|---|
| **Event-driven** | Azure Event Grid routes `BlobCreated` events; no polling |
| **Serverless** | Flex Consumption FC1 Function App; Cosmos DB Serverless – pay-per-use |
| **Zero-secret** | User-Assigned Managed Identity for all service-to-service auth |
| **Least privilege** | Scoped RBAC roles; network `default_action = Deny`; Cosmos Entra-only |
| **Infrastructure as Code** | 100% Terraform – all 29 resources declarative and versioned |
| **Compliance-first** | WORM + Legal Hold; non-PHI classification; audit-friendly blob metadata |
| **Geo-redundant** | RA-GRS: centralindia primary + southindia read-only secondary |

---

## 2. High-Level Architecture

```mermaid
flowchart LR
    subgraph Client["Clinician / PACS / Test Upload"]
        UP["DICOM Upload\n(raw-imaging container)"]
    end

    subgraph Identity["Governance & Identity"]
        UAMI["User-Assigned MI\nid-medimg-poc-func\n(Zero Hardcoded Secrets)"]
    end

    subgraph StorageAccount["stmedimgpocimgixxbu9\nADLS Gen2 · RA-GRS · HNS=true · Firewall=Deny"]
        RAW["raw-imaging\n(Hot — Ingestion)"]
        HOTARCH["hot-archive\ncold-archive\n(Lifecycle Tiering)"]
        COMPHOLD["compliance-hold\n(WORM 2555d + Legal Hold)"]
        WORMPOC["worm-poc\n(WORM 2555d Demo)"]
        ARCHDEMO["archive-demo\n(Isolated Archive Demo)"]
        LCM["Blob Lifecycle Management\nHot→Cool(180d)→Cold(540d)→Delete(2555d)"]
    end

    subgraph EventDriven["Event-Driven Pipeline"]
        EG["Event Grid System Topic\nevgt-medimg-poc\nBlobCreated · raw-imaging/*.dcm"]
        FN["func-medimg-poc-dq0qhr\nDicomMetadataProcessor\nFlex Consumption FC1 · Python 3.11"]
    end

    subgraph MetaCatalogue["Metadata Catalogue"]
        COSMOS["cosmos-medimg-poc-x7lz4j\nMedicalImagingDB / DicomMetadata\nServerless · /StudyInstanceUID partition"]
    end

    subgraph Network["Networking"]
        VNET["vnet-medimg-poc\n10.20.0.0/16"]
        SNET["snet-medimg-poc-func\n10.20.1.0/24\nService Endpoints: Storage + CosmosDB"]
    end

    subgraph DR["Geo-Redundancy"]
        SEC["southindia\nRead-Only Secondary\n(-secondary endpoint)"]
    end

    UP --> RAW
    RAW -->|"BlobCreated event"| EG
    EG -->|"Delivers to endpoint"| FN
    FN -->|"download blob via UAMI"| RAW
    FN -->|"create_item via UAMI"| COSMOS
    FN -->|"set_blob_metadata\n(dicom_processed=true)"| RAW
    LCM -.->|"Auto-tiers"| HOTARCH
    RAW -.->|"RA-GRS async"| SEC
    UAMI -.->|"Authenticates"| FN
    FN --- SNET
    SNET --- VNET
    VNET -.->|"VNet rule"| StorageAccount
    VNET -.->|"VNet rule"| COSMOS
```

---

## 3. Detailed Data Flow

```mermaid
sequenceDiagram
    participant U as Upload Client
    participant S as Azure Blob Storage<br/>(raw-imaging)
    participant EG as Azure Event Grid<br/>(evgt-medimg-poc)
    participant FN as DicomMetadataProcessor<br/>(Flex Consumption)
    participant PY as pydicom
    participant CDB as Cosmos DB<br/>(DicomMetadata)

    U->>S: PUT synthetic-ct-study-001.dcm<br/>(--auth-mode login, RBAC)
    S-->>EG: BlobCreated event<br/>{url, eTag, contentType}
    EG->>EG: Filter: raw-imaging/*.dcm
    EG->>FN: Deliver event (max_events_per_batch=1)
    FN->>S: get_blob_properties()<br/>(check dicom_processed + ETag)
    alt Duplicate ETag (Layer 1 idempotency)
        FN-->>EG: return duplicate_skipped
    else New or updated blob
        FN->>S: download_blob().readall()
        S-->>FN: DICOM bytes (544 bytes)
        FN->>PY: dcmread(BytesIO, stop_before_pixels=True)
        PY-->>FN: dataset{SOPInstanceUID, StudyInstanceUID,<br/>SeriesInstanceUID, Modality, StudyDate, PatientID}
        FN->>CDB: create_item(metadata_doc)
        alt Cosmos duplicate (Layer 2 idempotency)
            CDB-->>FN: CosmosResourceExistsError
            Note over FN: duplicate_in_cosmos=True
        else New document
            CDB-->>FN: 201 Created
        end
        FN->>S: set_blob_metadata({<br/>  dicom_processed=true,<br/>  dicom_processed_etag=eTag,<br/>  modality=CT,<br/>  acquisition_date=2026-11-27,<br/>  lifecycle_managed=true<br/>})
        FN-->>EG: return processed | duplicate_updated
    end
```

---

## 4. Azure Service Interaction Diagram

```mermaid
flowchart TD
    subgraph IdentityPlane["Identity Plane"]
        UAMI["id-medimg-poc-func\nUser-Assigned MI\nClientId: 2b0ab27c-..."]
    end

    subgraph DataPlane["Data Plane"]
        BLOB["stmedimgpocimgixxbu9\nBlob endpoint\n(read DICOM + write metadata)"]
        HOST["stmedimgpocfndq0qhr\nFunction Host Storage\n(locks, checkpoints, triggers)"]
        CDB["cosmos-medimg-poc-x7lz4j\nNoSQL endpoint\n(create/read document)"]
    end

    subgraph EventPlane["Event Plane"]
        EG["evgt-medimg-poc\nSystem Topic"]
        SUB["evgs-dicom-created-raw-imaging\nEvent Subscription"]
    end

    subgraph ComputePlane["Compute Plane"]
        FN["func-medimg-poc-dq0qhr\nFlex Consumption FC1"]
    end

    subgraph NetworkPlane["Network Plane"]
        SNET["snet-medimg-poc-func\n10.20.1.0/24\nSE: Storage + CosmosDB"]
    end

    UAMI -->|"Storage Blob Data Contributor"| BLOB
    UAMI -->|"Blob Owner + Queue + Table Contributor"| HOST
    UAMI -->|"Cosmos DB Built-in Data Contributor"| CDB
    UAMI -->|"Assigned to"| FN

    BLOB -->|"BlobCreated"| EG
    EG --> SUB
    SUB -->|"azure_function_endpoint"| FN

    FN -->|"ManagedIdentityCredential"| BLOB
    FN -->|"ManagedIdentityCredential"| CDB
    FN -->|"AzureWebJobsStorage__credential=managedidentity"| HOST

    FN --- SNET
    SNET -->|"VNet rule (Succeeded)"| BLOB
    SNET -->|"VNet rule (Succeeded)"| HOST
    SNET -->|"VNet rule"| CDB
```

---

## 5. Key Design Decisions

| Decision | Chosen Approach | Alternative Considered | Reason |
|---|---|---|---|
| **Storage HNS** | ADLS Gen2 (`is_hns_enabled = true`) | Regular Blob Storage | HNS enables directory-level operations (rename, move, ACL) aligned with DICOM Study/Series/SOP hierarchy |
| **WORM type** | Container-Level WORM (`azurerm_storage_container_immutability_policy`) | Version-Level WORM (`immutableStorageWithVersioning`) | Version-Level WORM **requires Blob Versioning**, which is **incompatible with HNS**. Container-Level is the only option. |
| **Long-term tier** | **Cold** (online) | Archive (offline) | Archive Standard rehydration takes up to **15 hours**; Cold is online with millisecond access — satisfies the <1hr retrieval SLA |
| **Function hosting** | **Flex Consumption FC1** | Classic Consumption Y1 | Y1 requires Azure Files keys (incompatible with `default_action=Deny` + managed identity); FC1 supports `UserAssignedIdentity` host storage auth + regional VNet integration |
| **Metadata store** | Cosmos DB Serverless (NoSQL) | Azure Table Storage | Native JSON aligns with DICOM/HL7 FHIR; Entra RBAC (`local_authentication_enabled=false`); near-\$0 idle |
| **Blob metadata vs Index Tags** | Blob Metadata (`x-ms-meta-*`) | Blob Index Tags (`x-ms-tags`) | Blob Index Tags are **not supported with Lifecycle Management on HNS** accounts |
| **Event Grid deploy** | Two-step (code first, subscription second) | Single apply | Event Grid validates `azure_function_endpoint` synchronously; must deploy code before creating subscription |
| **Network isolation** | Service Endpoints + VNet rules | Private Endpoints | Service Endpoints are free and sufficient for POC; Private Endpoints eliminate all public routing (required in production) |

---

## 6. What Is NOT Deployed in This POC

The following components appear in the architecture design (`docs/architecture.md`) but are **not yet deployed**:

| Component | Status | Priority for Production |
|---|---|---|
| Application Insights | Not provisioned | P0 — Flex Consumption SCM log streaming not supported (404); App Insights is only monitoring option |
| Private Endpoints | Not deployed (Service Endpoints used) | P0 — required for full network isolation |
| Azure Policy assignments | Defined but not live | P1 |
| Logic Apps notifications | Not deployed | P1 |
| Azure Monitor Workbook | Not deployed | P1 |
| Rehydration Function | Not implemented | P1 |
| Cosmos DB geo-replication | Single region only (centralindia) | P1 |
| Microsoft Defender for Storage | Not enabled | P0 |
| Customer-Managed Keys (CMK) | Not configured | P0 (for HIPAA) |
| Remote Terraform state backend | Local `.tfstate` file | P0 (for production) |

---

## 7. Terraform Module Map

```
terraform/
├── main.tf          → locals, resource-group module, monitoring module
├── storage.tf       → storage module (ADLS Gen2 account + containers)
├── lifecycle.tf     → azurerm_storage_management_policy (2 rules)
├── identity.tf      → identity module (UAMI + 4 RBAC assignments)
├── immutability.tf  → immutability module (WORM + Legal Hold)
├── function.tf      → VNet, subnet, func host storage, service plan, Function App
├── cosmosdb.tf      → Cosmos DB account, database, container, SQL role assignment
└── eventgrid.tf     → System Topic + subscription (gated by variable)

modules/
├── resource-group/  → azurerm_resource_group
├── storage/         → azurerm_storage_account + azurerm_storage_container (for_each)
├── identity/        → azurerm_user_assigned_identity + azurerm_role_assignment ×4
├── immutability/    → azurerm_storage_container_immutability_policy + terraform_data (legal hold)
└── monitoring/      → Log Analytics Workspace + Monitor Workbook (placeholder)
```

---

*Next: [04 – Azure Resource Inventory](./04-Azure-Resource-Inventory.md)*
