# 16 – Cost and Optimization

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale
**Date:** 2026-11-27
**Status:** POC active — costs are near-\$0 at synthetic test volume
**Index:** [← docs/README.md](README.md)

---

> [!NOTE]
> All cost figures are estimates based on Azure public pricing (India region, November 2026). Actual costs depend on data volume, request count, and Azure pricing changes. Run `terraform destroy` after demo to stop all billable resources.

---

## Table of Contents

1. [POC Cost Breakdown](#1-poc-cost-breakdown)
2. [Cost Optimization Decisions Made](#2-cost-optimization-decisions-made)
3. [Lifecycle Tier Savings Model](#3-lifecycle-tier-savings-model)
4. [Production Cost Model at Scale](#4-production-cost-model-at-scale)
5. [Cost Monitoring Gaps](#5-cost-monitoring-gaps)
6. [Production Cost Optimization Recommendations](#6-production-cost-optimization-recommendations)
7. [POC Cleanup](#7-poc-cleanup)

---

## 1. POC Cost Breakdown

The POC uses synthetic data only (~1 KB of DICOM). All costs are for infrastructure at rest with minimal requests.

| Resource | SKU / Tier | Estimated Monthly Cost |
|---|---|---|
| **Imaging Storage** `stmedimgpocimgixxbu9` | Standard_RAGRS, < 1 GB | ~\$0.05–0.20 |
| **Function Host Storage** `stmedimgpocfndq0qhr` | Standard_LRS, < 1 GB | ~\$0.02 |
| **Function App** `func-medimg-poc-dq0qhr` | Flex Consumption FC1, < 10k executions | ~\$0.00 (free grant) |
| **Event Grid** `evgt-medimg-poc` | System Topic, < 100k operations | ~\$0.00 (free tier) |
| **Cosmos DB** `cosmos-medimg-poc-x7lz4j` | Serverless, < 1 GB, < 1k operations | ~\$0.00–1.25 |
| **VNet** `vnet-medimg-poc` | Standard VNet, 0 peering, 0 gateway | ~\$0.00 |
| **Log Analytics** | ❌ Not deployed | \$0 |
| **Application Insights** | ❌ Not deployed | \$0 |
| **Private Endpoints** | ❌ Not deployed | \$0 |
| **TOTAL (POC at synthetic load)** | | **~\$0.07–1.47/mo** |

> [!TIP]
> The near-zero cost of this POC is intentional. Flex Consumption Functions, Serverless Cosmos DB, and Event Grid all have generous free tiers that absorb POC-level workloads. The \$1.25 Cosmos figure applies if the Free Tier credit is not active on the subscription.

---

## 2. Cost Optimization Decisions Made

| Decision | Why | Saving vs Alternative |
|---|---|---|
| **Cosmos DB Serverless** instead of Provisioned | Zero idle cost; POC has < 1k ops/month | Saves ~\$23+/mo vs minimum 400 RU/s provisioned |
| **Flex Consumption (FC1)** instead of Premium EP1 | No idle cost; scales to zero between invocations | Saves ~\$140/mo vs EP1 (always-on) |
| **Standard RA-GRS** instead of Premium GZRS | Meets geo-redundancy for medical data at fraction of cost | Saves ~40–60% vs Premium GZRS per GB |
| **Event Grid System Topic** instead of Custom Topic | System Topics are free for the topic resource; charges apply only to delivery operations | Saves ~\$0.60 per 1M events |
| **LRS for function host storage** | Function host storage is ephemeral (function packages + state); no need for geo-redundancy | Saves ~40% vs RA-GRS on host storage |
| **No Log Analytics / App Insights in POC** | Avoids \$2–10/mo ingestion cost for POC duration | Saves ~\$0.50–10/mo |
| **Service Endpoints** instead of Private Endpoints | Service Endpoints are free; Private Endpoints cost ~\$7/mo per endpoint + data processing | Saves ~\$14–28/mo for 2 Private Endpoints |
| **random_string suffix** for resource names | Avoids manual name management; Terraform manages uniqueness automatically | Operational saving (no naming conflicts) |

---

## 3. Lifecycle Tier Savings Model

The POC configures blob lifecycle management to automatically move DICOM data through storage tiers. This is the primary long-term cost driver for production medical imaging workloads.

### Azure Storage tier pricing (India region, approximate)

| Tier | Storage (/GB/mo) | Read Cost (per 10k ops) | Retrieval Cost |
|---|---|---|---|
| **Hot** | ~\$0.0208 | ~\$0.004 | \$0 |
| **Cool** | ~\$0.0115 | ~\$0.010 | \$0.01/GB |
| **Cold** | ~\$0.0045 | ~\$0.010 | \$0.03/GB |
| **Archive** | ~\$0.0018 | ~\$0.010 | \$0.022/GB + rehydration |

### 7-Year lifecycle cost model for 1 TB of DICOM data

| Period | Tier | Storage Cost (1 TB/mo) | Cumulative |
|---|---|---|---|
| Months 1–90 (days 0–90) | Hot | ~\$21.30/mo | ~\$1,917 |
| Months 4–12 (days 91–365) | Cool | ~\$11.78/mo | +~\$1,061 |
| Year 2 (days 366–730) | Cold | ~\$4.61/mo | +~\$553 |
| Years 3–7 (days 731–2555) | Archive | ~\$1.84/mo | +~\$1,106 |
| **Total 7-year storage cost** | | | **~\$4,637** |

**Without lifecycle management (Hot only, 7 years):**
~\$21.30/mo × 84 months = **~\$1,789 per TB** (Hot-only for first year, escalating with volume)

> [!TIP]
> For a 1 PB production deployment, the Archive tier reduces annual storage costs by approximately 90% compared to keeping data in Hot. Lifecycle management is not optional for large medical imaging archives — it is the primary cost control mechanism.

### POC lifecycle rules (from `terraform/lifecycle.tf`)

| Rule | Condition | Action |
|---|---|---|
| Move raw DICOM to Cool | Last modified > 90 days | `setBlobTier: Cool` |
| Move to Cold | Last modified > 365 days | `setBlobTier: Cold` |
| Move to Archive | Last modified > 730 days | `setBlobTier: Archive` |
| Delete from archive | Last modified > 2555 days | `delete` (if not WORM-protected) |

> [!WARNING]
> WORM-protected blobs (in `worm-poc` and `compliance-hold`) cannot be deleted by lifecycle rules during the immutability period (2555 days = 7 years). The lifecycle delete rule will be silently skipped for WORM-protected blobs. The immutability period and the lifecycle delete age should be aligned in production.

---

## 4. Production Cost Model at Scale

Conceptual cost breakdown for a 5 PB medical imaging archive in production. All figures are directional estimates only.

| Component | POC Config | Production Config | Estimated Monthly Cost (5 PB) |
|---|---|---|---|
| **Imaging Storage** | RAGRS, Hot | Mixed tiers via lifecycle | ~\$3,000–15,000 depending on tier mix |
| **Cosmos DB** | Serverless | Provisioned + multi-region | ~\$500–2,000 (depends on RU and regions) |
| **Function App** | Flex Consumption | Flex Consumption or Premium | ~\$50–500 (depends on execution volume) |
| **Event Grid** | System Topic | System Topic + dead-letter | ~\$5–50 (at 10M events/mo) |
| **Private Endpoints** | ❌ | 2× Private Endpoints | ~\$14/mo fixed |
| **Log Analytics** | ❌ | Log Analytics workspace | ~\$200–1,000 (depends on ingestion) |
| **Application Insights** | ❌ | Application Insights | ~\$100–500 |
| **Azure Policy** | ❌ | Policy assignments (built-in) | \$0 (built-in policies are free) |
| **Defender for Storage** | ❌ | Defender for Storage | ~\$10/SA/mo |

> [!NOTE]
> Production cost modelling requires actual data ingestion rates, query patterns, and retention policies. Engage Azure Pricing Calculator (`azure.microsoft.com/pricing/calculator`) with actual workload parameters.

---

## 5. Cost Monitoring Gaps

| Gap | Impact | Recommendation |
|---|---|---|
| **No Azure Cost Management alerts** | Unexpected cost spikes go undetected | Create budget alert at \$10/mo for POC; at appropriate threshold for production |
| **No cost allocation tags** | Cannot attribute costs to teams or projects | Add `project`, `team`, and `environment` tags to all resources via `local.common_tags` |
| **No Log Analytics** | Log ingestion cost unknown | Deploy workspace and set daily cap (e.g., 1 GB/day) before enabling all diagnostic settings |
| **No spending dashboard** | No visibility into daily/weekly burn | Create Azure Cost Management workbook or export to Power BI |

---

## 6. Production Cost Optimization Recommendations

1. **Enable Cosmos DB Free Tier** — Each Azure account gets one free-tier Cosmos DB account (\$0 for first 1,000 RU/s and 25 GB). Use for POC or non-critical workloads.

2. **Archive cold DICOM aggressively** — DICOM studies older than 1 year are rarely accessed in clinical practice. Move to Cold/Archive within 12–24 months of acquisition.

3. **Use Blob Inventory for cost reporting** — Enable Storage Blob Inventory to generate daily/weekly reports of blob count, size, and tier distribution without reading individual blobs.

4. **Set Event Grid dead-letter on a separate LRS account** — Dead-letter events are low-volume; use LRS (not RA-GRS) for the dead-letter container to minimise replication cost.

5. **Right-size Cosmos DB throughput** — Use autoscale provisioned throughput (scales 10×–100× of minimum) instead of fixed RU/s. Set minimum RU/s based on steady-state load, not peak.

6. **Enable Log Analytics daily cap** — Without a cap, a misconfigured diagnostic setting can generate gigabytes of logs and cost hundreds per month. Set the cap conservatively and increase as needed.

7. **Tag all resources for cost attribution** — Terraform `local.common_tags` already defines tags. Ensure `department`, `cost_center`, and `owner` tags are set before production deployment.

---

## 7. POC Cleanup

To stop all Azure charges from this POC:

```bash
cd terraform

# [READ-ONLY] Review what will be destroyed
terraform plan -destroy -out=destroy-plan

# [DESTRUCTIVE] Remove all 29 resources
terraform apply "destroy-plan"
```

> [!IMPORTANT]
> `terraform destroy` will succeed because WORM policies are **Unlocked** (`worm_lock_policies = false`). If WORM were locked, destroy would fail — immutability policies on locked containers cannot be removed, and the storage account cannot be deleted while they are active.

After destroy, verify the resource group is empty or deleted:

```bash
az group show -n rg-medimg-poc-centralindia --query provisioningState
```

Expected: `NotFound` (resource group deleted)

---

*All pricing figures are estimates based on Azure public pricing, India region, November 2026. No production billing data is available for this POC.*
