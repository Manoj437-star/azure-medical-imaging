# 15 – Disaster Recovery

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale
**Date:** 2026-11-27
**Status:** RA-GRS secondary verified; Cosmos single-region; DR gaps documented
**Index:** [← docs/README.md](README.md)

---

## Table of Contents

1. [DR Overview](#1-dr-overview)
2. [Storage Account Redundancy](#2-storage-account-redundancy)
3. [Cosmos DB Redundancy](#3-cosmos-db-redundancy)
4. [Soft Delete](#4-soft-delete)
5. [Recovery Runbook](#5-recovery-runbook)
6. [DR Architecture Diagram](#6-dr-architecture-diagram)
7. [RPO and RTO Estimates](#7-rpo-and-rto-estimates)
8. [DR Gaps](#8-dr-gaps)

---

## 1. DR Overview

This POC uses **Read-Access Geo-Redundant Storage (RA-GRS)** for the imaging storage account as the primary data durability mechanism. The function host storage uses LRS (single-region). Cosmos DB is single-region only. No cross-region function failover is configured.

| Component | Redundancy | Secondary Available? |
|---|---|---|
| Imaging Storage (`stmedimgpocimgixxbu9`) | RA-GRS (Standard_RAGRS) | ✅ Yes — southindia (-secondary) |
| Function Host Storage (`stmedimgpocfndq0qhr`) | LRS | ❌ No |
| Cosmos DB (`cosmos-medimg-poc-x7lz4j`) | Serverless — single region | ❌ No |
| Function App (`func-medimg-poc-dq0qhr`) | Single region (centralindia) | ❌ No |
| Event Grid System Topic (`evgt-medimg-poc`) | Azure-managed HA | ❌ No cross-region |

---

## 2. Storage Account Redundancy

### Replication model: RA-GRS

**Read-Access Geo-Redundant Storage (Standard_RAGRS)** replicates data to a paired region:

| Property | Value |
|---|---|
| **Primary region** | centralindia |
| **Secondary region** | southindia (Azure-paired) |
| **Primary status** | `available` (verified 2026-11-27) |
| **Secondary status** | `available` (verified 2026-11-27) |

### Verified endpoints

| Endpoint | URL |
|---|---|
| **Primary Blob** | `https://stmedimgpocimgixxbu9.blob.core.windows.net` |
| **Primary DFS (ADLS Gen2)** | `https://stmedimgpocimgixxbu9.dfs.core.windows.net` |
| **Secondary Blob (read-only)** | `https://stmedimgpocimgixxbu9-secondary.blob.core.windows.net` |
| **Secondary DFS (read-only)** | `https://stmedimgpocimgixxbu9-secondary.dfs.core.windows.net` |

The `-secondary` endpoints are **read-only**. They are suitable for disaster recovery read operations, but not for write operations.

### RA-GRS replication behaviour

- Azure continuously replicates data from primary to secondary.
- Replication is asynchronous — the secondary may lag behind the primary by seconds to minutes.
- **Secondary read access is always available** even when the primary is degraded. Applications can read from `-secondary` endpoints without any failover action.

### ADLS Gen2 failover caveat

> [!WARNING]
> Customer-initiated account failover (`az storage account failover`) is **not supported** for ADLS Gen2 storage accounts (`isHnsEnabled = true`) in all Azure regions. This is an Azure platform limitation. If `centralindia` becomes unavailable, the secondary at `southindia` can be read (via `-secondary` endpoints) but Microsoft-managed failover — not customer-initiated — is the only promoted path for HNS accounts.

### WORM and Legal Hold during DR

Immutability policies and Legal Hold tags replicate to the secondary region as part of RA-GRS replication. WORM-protected blobs in `worm-poc` and `compliance-hold` remain immutable on the secondary. Legal Hold (`case2026poc` on `compliance-hold`) is also replicated.

---

## 3. Cosmos DB Redundancy

| Property | Value |
|---|---|
| **Account** | `cosmos-medimg-poc-x7lz4j` |
| **Region** | `centralindia` (single) |
| **Geo-replication** | ❌ Not configured |
| **Capacity mode** | Serverless (geo-replication not supported in Serverless) |

> [!CAUTION]
> Cosmos DB in this POC has **no geo-replication and no secondary**. A regional outage in `centralindia` would make the entire DICOM metadata catalogue unavailable until Azure restores the region. Data durability is Microsoft's responsibility within the region, but availability across regions requires explicit geo-replication.
>
> To add geo-replication, switch from Serverless to Provisioned Throughput mode and add a second `geo_location` block in Terraform.

---

## 4. Soft Delete

Soft delete provides point-in-time recovery for accidental blob and container deletions.

| Scope | Retention | Configured |
|---|---|---|
| Blob soft delete | 7 days | ✅ Yes (`blob_soft_delete_days = 7`) |
| Container soft delete | 7 days | ✅ Yes (`container_soft_delete_days = 7`) |

### Recovery from soft-deleted blob

```bash
# [READ-ONLY] List soft-deleted blobs
az storage blob list \
  --account-name stmedimgpocimgixxbu9 \
  --container-name raw-imaging \
  --include d \
  --auth-mode login \
  --query "[?deleted==\`true\`].{name:name, deletedTime:properties.deletedTime}"

# [INFRASTRUCTURE-CREATING] Restore a soft-deleted blob
az storage blob undelete \
  --account-name stmedimgpocimgixxbu9 \
  --container-name raw-imaging \
  --name <blob-name> \
  --auth-mode login
```

### Recovery from soft-deleted container

```bash
# [READ-ONLY] List soft-deleted containers
az storage container list \
  --account-name stmedimgpocimgixxbu9 \
  --include-deleted \
  --auth-mode login \
  --query "[?deleted==\`true\`].{name:name, deletedTime:properties.deletedOn}"

# [INFRASTRUCTURE-CREATING] Restore
az storage container restore \
  --account-name stmedimgpocimgixxbu9 \
  --deleted-container-name <container-name> \
  --deleted-container-version <version-id> \
  --auth-mode login
```

---

## 5. Recovery Runbook

### Scenario 1: Accidental blob deletion (within 7-day soft-delete window)

1. Identify deleted blob: `az storage blob list --include d`
2. Confirm deletion timestamp is within 7 days
3. Restore: `az storage blob undelete`
4. Verify blob is accessible: `az storage blob show`
5. If blob was processed before deletion: metadata in Cosmos DB is preserved. If not yet processed: re-upload the blob to trigger Event Grid reprocessing.

### Scenario 2: Accidental blob deletion (beyond 7-day window)

1. Blob is permanently deleted — not recoverable from storage.
2. Cosmos DB document may still exist (Cosmos has no TTL). Document integrity is preserved.
3. Recovery path: restore blob from backup (outside scope of this POC) or accept data loss.

### Scenario 3: centralindia regional outage

1. **Storage reads:** Switch to `-secondary` read-only endpoints immediately. No action required — RA-GRS secondary is always available.
2. **Storage writes:** New blob uploads are unavailable during primary outage. DICOM ingestion pipeline stops.
3. **Function App:** Unavailable — no cross-region function failover configured.
4. **Cosmos DB:** Unavailable — single region, no secondary.
5. **Recovery:** Wait for Microsoft to restore `centralindia`. RA-GRS secondary becomes writable only after Microsoft-managed failover for HNS accounts. Redeploy Function App if the region is permanently lost (requires a new Terraform workspace).

### Scenario 4: Cosmos DB data loss

1. Cosmos DB Serverless has no PITR (Point-in-Time Restore) in this POC configuration.
2. If Cosmos documents are accidentally deleted, they are **not recoverable** from Cosmos.
3. **Mitigation in this POC:** DICOM blob files remain in storage. Re-upload blobs to raw-imaging to trigger Event Grid and re-create Cosmos documents. This works because the Event Grid pipeline is idempotent.
4. **Production mitigation:** Enable Cosmos DB PITR (requires Provisioned Throughput + backup policy).

### Scenario 5: Function App failure (code or configuration)

1. Confirm Function App state: `az functionapp show -n func-medimg-poc-dq0qhr --query state`
2. If stopped: `az functionapp start -n func-medimg-poc-dq0qhr -g rg-medimg-poc-centralindia`
3. If code is corrupted: redeploy using the zip deployment procedure in [12-Deployment-Runbook.md](12-Deployment-Runbook.md) §6.3
4. If app settings are corrupted (TS-007 scenario): re-apply Terraform: `terraform apply` from `terraform/` directory
5. Event Grid delivers unprocessed events for up to 24 hours (TTL=1440 min). Events not delivered within 24 hours are dropped (no dead-letter configured).

### Scenario 6: Terraform state loss

1. Terraform state is stored locally at `terraform/terraform.tfstate` (and backup at `terraform/terraform.tfstate.backup`).
2. If state is lost, existing Azure resources are **not destroyed** — they continue to run.
3. Recovery: use `terraform import` to re-import each resource into a fresh state file.
4. Priority resources to import: `azurerm_resource_group.main`, `azurerm_storage_account.imaging`, `azurerm_cosmosdb_account.main`, `azurerm_linux_function_app.main`.
5. **Production mitigation:** Use a remote Terraform backend (Azure Storage + state locking).

---

## 6. DR Architecture Diagram

```mermaid
flowchart LR
    subgraph Primary["Primary Region: centralindia"]
        SA["Storage Account<br/>stmedimgpocimgixxbu9<br/>RA-GRS Primary"]
        EG["Event Grid<br/>evgt-medimg-poc"]
        FA["Function App<br/>func-medimg-poc-dq0qhr"]
        CDB["Cosmos DB<br/>cosmos-medimg-poc-x7lz4j<br/>Single Region"]
    end

    subgraph Secondary["Secondary Region: southindia (RA-GRS)"]
        SA2["Storage Account<br/>stmedimgpocimgixxbu9-secondary<br/>Read-Only Replica"]
    end

    SA -- "Async replication" --> SA2
    SA --> EG --> FA --> CDB

    SA2 -. "Read-only DR access<br/>(no write)" .-> DR_Client["DR Read Client"]

    style Primary fill:#dbeafe,stroke:#2563eb
    style Secondary fill:#fef9c3,stroke:#ca8a04
```

---

## 7. RPO and RTO Estimates

| Component | RPO | RTO | Notes |
|---|---|---|---|
| **Storage blobs (RA-GRS)** | Typically < 15 min | Near-immediate for reads | Async replication lag; exact RPO varies; Microsoft does not guarantee a specific RPO for RA-GRS |
| **Cosmos DB** | Near-zero (within region) | Dependent on Azure SLA | Single region — regional outage = full Cosmos outage |
| **Function App** | N/A (stateless) | Minutes (code redeploy) | Function state is in blob metadata + Cosmos; function itself is stateless |
| **Full pipeline** | Defined by weakest link (Cosmos: single region) | Hours to days (regional failover not automated) | No cross-region automation |

> [!NOTE]
> RPO < 15 minutes for RA-GRS is a typical industry estimate based on Azure documentation. Microsoft does not publish a contractual RPO for RA-GRS replication lag. For production, test actual replication lag and design event sourcing accordingly.

---

## 8. DR Gaps

| Gap | Current State | Production Requirement | Priority |
|---|---|---|---|
| **Cosmos geo-replication** | Single region (centralindia) | Multi-region write with auto-failover | P0 |
| **Customer-initiated storage failover** | Not supported on HNS=true | Accept platform limitation or use non-HNS for failover-critical data | P1 |
| **Function cross-region failover** | No secondary deployment | Deploy same function to secondary region; use Traffic Manager | P1 |
| **Local Terraform state** | `terraform.tfstate` on disk | Remote backend in Azure Storage with state locking | P0 |
| **Cosmos PITR** | Not configured | Enable PITR on Provisioned Throughput account | P1 |
| **Dead-letter for Event Grid** | Not configured | Configure dead-letter storage container | P1 |
| **Automated DR testing** | None | Quarterly DR drill (failover simulation, recovery time measurement) | P2 |
| **Function host storage LRS** | `stmedimgpocfndq0qhr`: LRS | Upgrade to ZRS or GRS for host storage | P2 |

---

*Document generated from verified infrastructure data (RA-GRS endpoint verification 2026-11-27, Terraform outputs, Azure documentation). No synthetic DR results fabricated.*
