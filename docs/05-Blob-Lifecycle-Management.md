# 05 – Blob Lifecycle Management

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale (POC)
**Date:** 2026-11-27
**Back to:** [docs/README.md](./README.md)

---

## 1. Overview

Azure Blob Lifecycle Management automatically transitions blobs between access tiers and schedules deletion based on configurable age rules. This eliminates manual data management and reduces storage costs by moving aging DICOM images from expensive Hot tier to progressively cheaper Cool and Cold tiers, while preserving compliance rules.

**Resource:** `azurerm_storage_management_policy.imaging` on `stmedimgpocimgixxbu9`
**Verified live:** 2026-11-27

---

## 2. Storage Access Tiers

| Tier | Access Pattern | First-Byte Latency | Relative Cost | Min Storage Duration | Use Case in POC |
|---|---|---|---|---|---|
| **Hot** | Online | Milliseconds | Highest | None | Active images (0–180 days) |
| **Cool** | Online | Milliseconds | ~40% less than Hot | 30 days | Recent archive (180–540 days) |
| **Cold** | Online | Milliseconds | ~60% less than Hot | 90 days | Long-term retention (540–2555 days) |
| **Archive** | **Offline** | — | ~90% less than Hot | **180 days** | **NOT in production lifecycle** (see §4) |

> [!IMPORTANT]
> **Cold tier is online** — blobs in Cold tier are accessible immediately with millisecond latency, satisfying the business requirement of image retrieval within 1 hour. Archive tier is offline and excluded from the production lifecycle.

---

## 3. Lifecycle Timeline

```mermaid
flowchart LR
    D0["Day 0\nUpload to raw-imaging\nHot Tier"]
    D180["Day 180\ntierToCool\n(after modification)"]
    D540["Day 540\ntierToCold\n(after modification)"]
    D2555["Day 2555\nDelete Eligible\n(WORM/Legal Hold\nmay block)"]

    D0 -->|"180 days since modification"| D180
    D180 -->|"540 days since modification"| D540
    D540 -->|"2555 days since modification"| D2555

    style D0 fill:#ff9900,color:#000
    style D180 fill:#0078d4,color:#fff
    style D540 fill:#004275,color:#fff
    style D2555 fill:#666,color:#fff
```

---

## 4. Configured Lifecycle Rules

### Rule 1: `medical-imaging-production-lifecycle`

Applies to production imaging containers:

```hcl
rule {
  name    = "medical-imaging-production-lifecycle"
  enabled = true

  filters {
    prefix_match = ["raw-imaging/", "hot-archive/", "cold-archive/"]
    blob_types   = ["blockBlob"]
  }

  actions {
    base_blob {
      tier_to_cool_after_days_since_modification_greater_than = 180
      tier_to_cold_after_days_since_modification_greater_than = 540
      delete_after_days_since_modification_greater_than       = 2555
    }
  }
}
```

| Action | Threshold | Description |
|---|---|---|
| `tierToCool` | 180 days after modification | Hot → Cool |
| `tierToCold` | 540 days after modification | Cool → Cold |
| `delete` | 2555 days after modification | Delete eligible (WORM/Legal Hold may block) |

### Rule 2: `compliance-hold-tiering-no-delete`

Applies to the compliance container — tiers for cost saving but **never auto-deletes**:

```hcl
rule {
  name    = "compliance-hold-tiering-no-delete"
  enabled = true

  filters {
    prefix_match = ["compliance-hold/"]
    blob_types   = ["blockBlob"]
  }

  actions {
    base_blob {
      tier_to_cool_after_days_since_modification_greater_than = 180
      tier_to_cold_after_days_since_modification_greater_than = 540
      # No delete rule — WORM + Legal Hold govern deletion
    }
  }
}
```

---

## 5. Container Scope Summary

| Container | Rule Applied | tierToCool | tierToCold | Delete | Reason |
|---|---|---|---|---|---|
| `raw-imaging` | Rule 1 | 180 days | 540 days | 2555 days | Active ingestion; full lifecycle |
| `hot-archive` | Rule 1 | 180 days | 540 days | 2555 days | Archive hot-tier images |
| `cold-archive` | Rule 1 | 180 days | 540 days | 2555 days | Archive cold-tier images |
| `compliance-hold` | Rule 2 | 180 days | 540 days | **No delete** | Legal Hold + WORM govern deletion |
| `rehydration-test` | **None** | — | — | — | Excluded: isolated for rehydration demo |
| `archive-demo` | **None** | — | — | — | Excluded: isolated Archive rehydration demo |
| `worm-poc` | **None** | — | — | — | Excluded: WORM demo isolation |

---

## 6. Why Archive Tier Is Excluded from Production Lifecycle

> [!WARNING]
> Archive tier is **not included** in the production lifecycle rules (`medical-imaging-production-lifecycle` has no `tierToArchive` action). This is a deliberate design decision driven by the business retrieval SLA.

| Aspect | Archive Tier | Cold Tier |
|---|---|---|
| Access state | **Offline** (must rehydrate before reading) | **Online** (direct read, no rehydration) |
| Standard rehydration time | Up to **15 hours** | None — instant access |
| High Priority rehydration time | Up to **~1 hour** for objects < 10 GB | None |
| Min storage duration | **180 days** (early deletion incurs prorated fee) | 90 days |
| Retrieval cost | High per-GB retrieval fee | Lower retrieval cost |
| Business SLA compliance | **Fails** <1hr SLA for files > 10 GB | **Passes** <1hr SLA |

The `archive-demo` container is **completely excluded** from lifecycle management and reserved solely for demonstrating Standard vs. High Priority Archive rehydration patterns.

---

## 7. Important Limitations and Caveats

### 7.1 Date Basis: `daysAfterModificationGreaterThan`

The lifecycle rules use **Last-Modified timestamp** as the date basis:

- Each blob's `Last-Modified` is updated when its **content** changes (re-upload).
- Writing **blob metadata** (`x-ms-meta-*`, e.g., `dicom_processed=true`) also updates `Last-Modified`.

> [!WARNING]
> The DICOM pipeline calls `set_blob_metadata()` after processing. This resets `Last-Modified` on the blob, potentially delaying lifecycle transitions by the metadata write time. In production, consider using `daysAfterCreationGreaterThan` to anchor on the original upload date.

### 7.2 Calendar-Year Approximations

The day counts `180`, `540`, `2555` are POC approximations:

| Intended Period | Calendar Reality | POC Value | Production Recommendation |
|---|---|---|---|
| 6 calendar months | 181–184 days (varies by month) | `180` | `184` or `daysAfterCreationGreaterThan` |
| 18 calendar months | ~547–549 days | `540` | `549` |
| 7 calendar years | 2556–2557 days (1–2 leap years) | `2555` | `2557`–`2560` |

### 7.3 Lifecycle Policy Execution Timing

- Rules run **asynchronously** — typically once every 24–48 hours after creation or update.
- For POC demonstration (where we cannot wait 180–2555 days), the policy structure and container isolation is verified structurally via ARM API.

### 7.4 WORM and Legal Hold Precedence

Lifecycle Management **never** overrides active WORM retention or Legal Holds:

- If a blob in `compliance-hold` matches a `delete` rule (which Rule 2 does not have), Azure would still **block deletion** if a 2555-day WORM retention or Legal Hold is active.
- Rule 2 explicitly has no `delete` action for extra safety.

### 7.5 HNS-Specific Behaviors (ADLS Gen2)

- Blob Index Tags (`x-ms-tags`) are **not supported** with Lifecycle Management on HNS-enabled accounts. The pipeline uses Blob Metadata (`x-ms-meta-*`) instead.
- `delete` actions on HNS accounts remove matching files first; empty parent directories are cleaned in subsequent policy runs.
- Only `blockBlob` type is covered by these rules; `appendBlob` and `pageBlob` are excluded.

---

## 8. Terraform Variables Controlling Lifecycle

| Variable | Default | Description |
|---|---|---|
| `lifecycle_cool_days` | `180` | Days after modification before tier to Cool |
| `lifecycle_cold_days` | `540` | Days after modification before tier to Cold |
| `lifecycle_delete_days` | `2555` | Days after modification before delete eligibility |

These are passed to both the `storage` module and `lifecycle.tf` via `var.*`.

---

## 9. Verification Commands

```powershell
# READ-ONLY: Inspect live lifecycle policy rules
az storage account management-policy show `
  -g rg-medimg-poc-centralindia `
  --account-name stmedimgpocimgixxbu9 `
  --query "policy.rules[].{name:name,enabled:enabled,prefixes:definition.filters.prefixMatch}" `
  -o table
```

**Expected output (verified 2026-11-27):**

| name | enabled | prefixes |
|---|---|---|
| medical-imaging-production-lifecycle | True | raw-imaging/, hot-archive/, cold-archive/ |
| compliance-hold-tiering-no-delete | True | compliance-hold/ |

---

*Next: [06 – WORM and Legal Hold](./06-WORM-and-Legal-Hold.md)*
