# 06 – WORM and Legal Hold

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale (POC)
**Date:** 2026-11-27
**Back to:** [docs/README.md](./README.md)

---

> [!CAUTION]
> **Critical Distinction:** This POC uses **Unlocked** WORM policies (`locked = false`). An Unlocked policy protects blobs during the retention period but CAN be modified or deleted by an administrator. **This is NOT equivalent to a Locked WORM policy**, which is irreversible and required for true regulatory compliance (HIPAA, SEC 17a-4, CFTC). Never claim Unlocked WORM satisfies immutability audit requirements.

---

## 1. What WORM Means in Azure

**WORM (Write Once, Read Many)** is an immutability enforcement mechanism:

- Blobs within an active retention window **cannot be overwritten, renamed, moved, or deleted** — not even by subscription owners or Microsoft Support.
- Provides tamper-evident storage aligned with regulatory requirements (HIPAA, SEC 17a-4(f), CFTC 1.31, ISO 27001).
- Azure enforces WORM at the **Azure platform level** — it cannot be bypassed by application code or admin credentials while active.

---

## 2. WORM Type: Container-Level (Required for HNS/ADLS Gen2)

> [!IMPORTANT]
> ADLS Gen2 (`is_hns_enabled = true`) accounts support **only Container-Level WORM**. Version-Level WORM (`immutableStorageWithVersioning`) requires Blob Versioning, which is **incompatible with Hierarchical Namespace**. This is an Azure platform constraint, not a design preference.

| WORM Type | Terraform Resource | Supported on ADLS Gen2 (HNS) |
|---|---|---|
| **Container-Level Time-Based Retention** | `azurerm_storage_container_immutability_policy` | ✅ Yes |
| Container-Level Legal Hold | `terraform_data` + `az storage container legal-hold` | ✅ Yes |
| Version-Level WORM | `immutableStorageWithVersioning` | ❌ No (requires Blob Versioning; incompatible with HNS) |

---

## 3. Unlocked vs. Locked WORM Policies

This is the most critical distinction in the entire WORM implementation:

| Aspect | Unlocked (`locked = false`) — **THIS POC** | Locked (`locked = true`) — **NOT deployed** |
|---|---|---|
| Blob protection | ✅ Protects blobs against overwrite/delete during retention period | ✅ Same protection |
| Admin can modify retention | ✅ Yes (admin can extend or shorten retention, or delete the policy) | ❌ No (retention can ONLY be extended, never shortened) |
| Admin can delete the policy | ✅ Yes | ❌ No — container and account cannot be deleted until every blob expires |
| `terraform destroy` succeeds | ✅ Yes | ❌ No — destroy is blocked for 2555 days per blob |
| Regulatory compliance (HIPAA, SEC 17a-4) | ⚠️ Partial (demonstrates mechanism; does not satisfy audit requirements) | ✅ Required for audit |
| Reversible | ✅ Yes | ❌ **Irreversible — cannot be unlocked by anyone, including Microsoft Support** |
| Retention modification | Extend OR shorten | Extend only (up to 5 times) |

> [!WARNING]
> **Never lock a WORM policy in this POC without first verifying the container/account can be abandoned for the full 7-year retention period.** For testing lock behavior, use a separate dedicated container with `worm_retention_days = 1` (1-day retention).

Terraform variable controlling this: `worm_lock_policies = false` (default; kept false throughout this POC).

---

## 4. Configured WORM Policies

### 4.1 `worm-poc` Container

```hcl
resource "azurerm_storage_container_immutability_policy" "time_based" {
  for_each = var.time_based_containers

  storage_container_resource_manager_id = each.value.container_id
  immutability_period_in_days           = each.value.retention_days  # 2555
  locked                                = var.lock_policies           # false
  protected_append_writes_enabled       = false
}
```

| Property | Value |
|---|---|
| Container | `worm-poc` |
| Retention Period | 2555 days (≈7 years) |
| State | **Unlocked** |
| Protected Append Writes | false |
| Verified | 2026-11-27 (ARM control plane) |
| Data-plane test | NOT EXECUTED (requires authorised data-plane access) |

### 4.2 `compliance-hold` Container

| Property | Value |
|---|---|
| Container | `compliance-hold` |
| Retention Period | 2555 days (≈7 years) |
| State | **Unlocked** |
| Protected Append Writes | false |
| Legal Hold | Active (`case2026poc`) |

> [!NOTE]
> `compliance-hold` has **both** a time-based WORM retention policy (2555 days, Unlocked) **and** an active container-level Legal Hold. When both are active, **both conditions** must be satisfied before deletion is permitted: the WORM retention must expire AND all Legal Hold tags must be cleared.

---

## 5. Container Legal Hold

### 5.1 What Legal Hold Is

A **container-level Legal Hold** is an indefinite immutability enforcement that:
- Has **no fixed expiry date** — remains active until explicitly cleared by an administrator.
- Prevents all blob overwrite and deletion within the container, regardless of any time-based retention policy.
- Is independent of the WORM time-based retention — both can coexist.
- Is enforced at the **Azure ARM/platform level** (not at the application or blob metadata level).

### 5.2 Configuration

| Property | Value |
|---|---|
| Container | `compliance-hold` |
| Tag | `CASE2026POC` (input) → `case2026poc` (Azure normalises Legal Hold tags to lowercase) |
| `hasLegalHold` | `true` |
| Verified | `az storage container legal-hold show` → `hasLegalHold: true` |

> [!IMPORTANT]
> Azure normalises Legal Hold tags to **lowercase**. The Terraform input is `CASE2026POC` but Azure stores and returns it as `case2026poc`. This is expected behaviour.

### 5.3 Terraform Implementation

`azurerm` v4.81.0 has **no native `azurerm_storage_container_legal_hold` resource**. The `modules/immutability` module uses `terraform_data` with `local-exec` provisioner and Azure CLI:

```hcl
resource "terraform_data" "legal_hold" {
  for_each = var.legal_hold_containers

  provisioner "local-exec" {
    interpreter = ["PowerShell", "-Command"]
    command     = "az storage container legal-hold set --resource-group '...' --account-name '...' --container-name '...' --tags CASE2026POC --output none"
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["PowerShell", "-Command"]
    command     = "az storage container legal-hold clear --resource-group '...' --account-name '...' --container-name '...' --tags CASE2026POC --output none"
  }
}
```

**Requirement:** `az` CLI must be authenticated before `terraform apply` or `terraform destroy`.

---

## 6. How WORM Interacts With Other Controls

```mermaid
flowchart TD
    DEL["Blob Delete Request"]
    WR["WORM Retention Active?\n(blob_creation + 2555 days > now)"]
    LH["Legal Hold Active?\n(hasLegalHold=true)"]
    LC["Lifecycle Delete Rule\n(daysAfterModification > 2555)"]
    BLOCK1["BLOCKED\nAzure returns 409 Conflict\nBlobImmutableDueToPolicy"]
    BLOCK2["BLOCKED\nAzure returns 409 Conflict\nBlobImmutableDueToLegalHold"]
    ALLOW["Deletion Permitted"]

    DEL --> WR
    WR -->|"Yes"| BLOCK1
    WR -->|"No"| LH
    LH -->|"Yes"| BLOCK2
    LH -->|"No"| LC
    LC -->|"Rule matches"| ALLOW
    LC -->|"No rule"| ALLOW
```

**Key rule:** Lifecycle Management `delete` rules are **always overridden** by active WORM retention or Legal Hold. Azure blocks the deletion and the blob remains in its current tier until retention expires and all holds are cleared.

---

## 7. WORM Retention Calculation

Retention is calculated **per blob** from its **creation/write timestamp**:

```
Retention Expiry = blob_created_at + retention_period_in_days
```

- When `compliance-hold` or `worm-poc` received its first blob, that blob's retention expiry became `upload_date + 2555 days`.
- Each new blob uploaded to the container gets its own independent expiry.
- This is the **container policy retention period** applied per-blob — not from the container policy creation date.

---

## 8. Data-Plane Delete Prevention Test Status

| Test | Status | Reason |
|---|---|---|
| Upload to `worm-poc` / `compliance-hold` | NOT EXECUTED | Requires authorised data-plane access (firewall `ipRules=[]`) |
| Overwrite attempt → `409 Conflict` | NOT EXECUTED | Same |
| Delete attempt under WORM → `409 Conflict` | NOT EXECUTED | Same |
| Delete attempt under Legal Hold → `409 Conflict` | NOT EXECUTED | Same |
| Clear Legal Hold → retry delete (still blocked by WORM) | NOT EXECUTED | Same |

Control-plane configuration is **verified live** (WORM policies and Legal Hold confirmed via ARM API). Data-plane behaviour confirmation is deferred until authorised access is established.

---

## 9. Production Upgrade Path for WORM

For production HIPAA/regulatory compliance:

1. **Lock the WORM policy** (`worm_lock_policies = true`) on a container holding real patient data. Test this first on a short-retention (1-day) isolated container.
2. **Verify data-plane immutability** by attempting upload, overwrite, and delete — all should return `409 Conflict`.
3. **Sign a Microsoft Business Associate Agreement (BAA)**.
4. **Document the WORM lock event** in your compliance audit trail.
5. **Never attempt `terraform destroy`** on locked containers — it will fail until all blobs' retention periods expire.

---

*Next: [07 – Security and Networking](./07-Security-and-Networking.md)*
