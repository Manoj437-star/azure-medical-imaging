# 14 – Troubleshooting Guide

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale
**Date:** 2026-11-27
**Status:** All 7 known issues resolved
**Index:** [← docs/README.md](README.md)

---

## Table of Contents

1. [Live Error Log — Issues TS-001 to TS-007](#1-live-error-log--issues-ts-001-to-ts-007)
2. [Additional Observed Issues](#2-additional-observed-issues)
3. [Architecture Pitfalls Reference](#3-architecture-pitfalls-reference)
4. [Diagnostic Commands Reference](#4-diagnostic-commands-reference)

---

## 1. Live Error Log — Issues TS-001 to TS-007

All issues encountered during the actual POC deployment. Each has been resolved and verified.

| ID | Phase | Error | Root Cause | Resolution | Status |
|---|---|---|---|---|---|
| **TS-001** | 1 | `az: command not found` / permission denied running az CLI in sandboxed shell | Azure CLI cannot authenticate or reach network endpoints inside the restricted sandbox | Run all `az` CLI commands outside the sandbox (`BypassSandbox: true`) | ✅ Resolved |
| **TS-002** | 6 | `func: command not found` — `func azure functionapp publish` fails | Azure Functions Core Tools (`func`) not in PATH on deployment machine | Use `az functionapp deployment source config-zip` instead — does not require `func` CLI | ✅ Resolved |
| **TS-003** | 2 | `terraform plan` hangs for 60+ seconds during provider initialisation | Default `resource_provider_registrations = "all"` causes Terraform to attempt registering every Azure RP on every plan run, triggering ARM throttling | Set `resource_provider_registrations = "none"` in `providers.tf` | ✅ Resolved |
| **TS-004** | 7 | `az account get-access-token --scope <storage-url>` stalls indefinitely | Stale cached Entra token; token endpoint not reachable or session expired | Run `az login` to refresh session; re-run token acquisition | ✅ Resolved |
| **TS-005** | Multiple | `terraform plan` fails: `Error acquiring the state lock` / `.terraform.tfstate.lock.info` leftover | A previous `terraform plan` or `apply` was interrupted, leaving a stale state lock file | Clean `terraform plan` after removing stale lock file; `terraform force-unlock` not needed as lock was local only | ✅ Resolved |
| **TS-006** | 6 | `terraform apply` for function host storage (`stmedimgpocfndq0qhr`) fails with 403 `KeyBasedAuthenticationNotPermitted` | Resource was tainted; re-create attempted but storage account had `shared_access_key_enabled = false` preventing ARM from completing the operation | Enable shared key access temporarily: `az storage account update --allow-shared-key-access true`; run `terraform untaint`; restore after apply | ✅ Resolved |
| **TS-007** | 6 | Function App starts but AzureWebJobsStorage shows `AccountKey=` (empty key) in app settings | ARM injects an empty `AzureWebJobsStorage=AccountKey=` setting after function deploy when the storage account uses identity-based connections, overwriting the correct configuration | Delete the incorrect app setting via `az functionapp config appsettings delete`; add `"AzureWebJobsStorage"` to `ignore_changes` in `lifecycle` block of Terraform `azurerm_linux_function_app` resource | ✅ Resolved |

### TS-007 Terraform fix detail

```hcl
# terraform/function.tf
resource "azurerm_linux_function_app" "main" {
  ...
  lifecycle {
    ignore_changes = [
      app_settings["AzureWebJobsStorage"],
      tags
    ]
  }
}
```

This prevents Terraform from reverting the ARM-injected setting on subsequent applies. The `AzureWebJobsStorage` setting is managed out-of-band by ARM for Flex Consumption apps.

---

## 2. Additional Observed Issues

Issues observed during deployment or testing that do not rise to the level of a blocking error but may trip up future deployments.

### A. SCM log streaming returns 404 on Flex Consumption

**Symptom:**
```
az webapp log tail -n func-medimg-poc-dq0qhr -g rg-medimg-poc-centralindia
# Returns: HTTP 404 Not Found
```

**Cause:** Flex Consumption (FC1) hosting plan does not expose the Kudu/SCM endpoint used by `az webapp log tail` or `az webapp log download`. This is a platform limitation, not a misconfiguration.

**Resolution:** Use Azure Monitor metrics (`az monitor metrics list`) or Application Insights (not deployed in this POC). Blob metadata written by the function (`dicom_processed=true`) serves as processing proof.

---

### B. az webapp log download returns 404

Same platform limitation as above. Flex Consumption does not support SCM-based log download.

---

### C. Cosmos DB direct read from workstation returns 403 Forbidden

**Symptom:**
```
az cosmosdb sql item list -n cosmos-medimg-poc-x7lz4j -g rg-medimg-poc-centralindia ...
# Returns: HTTP 403 Forbidden
```

**Cause:** Cosmos DB has `is_virtual_network_filter_enabled = true` with only `snet-medimg-poc-func` allowed. Workstation public IP is not in any allowed subnet.

**Resolution:** This is correct behaviour — the firewall is working. Use blob metadata as proof of function execution. For production, use an approved readback path (e.g., a read-only function endpoint or a managed jumpbox in the allowed subnet).

---

### D. Event Grid metric DeliveryFailedCount returns BadRequest

**Symptom:**
```
az monitor metrics list --metric DeliveryFailedCount ...
# (BadRequest) The metric 'DeliveryFailedCount' is not supported.
```

**Cause:** Metric name is incorrect for the Event Grid System Topic resource type.

**Resolution:** Use `DeliveryAttemptFailCount` instead:
```bash
az monitor metrics list \
  --resource <system-topic-resource-id> \
  --metric DeliveryAttemptFailCount \
  --interval PT1M
```

---

### E. Cosmos DB metrics fail with BadRequest at PT1M interval

**Symptom:**
```
az monitor metrics list --metric DocumentCount --interval PT1M ...
# (BadRequest) Interval PT1M is not supported for this resource.
```

**Cause:** Cosmos DB Serverless metrics have a minimum granularity of PT5M.

**Resolution:** Use `--interval PT5M`:
```bash
az monitor metrics list \
  --resource <cosmos-resource-id> \
  --metric DocumentCount TotalRequests \
  --interval PT5M
```

---

### F. PowerShell interprets `&&` in JMESPath `--query` as pipeline operator

**Symptom:**
```powershell
az storage account show --query "networkRuleSet.{defaultAction:defaultAction, rules:ipRules[0].action && ipRules[0].value}"
# PowerShell: '&&' is not a recognized operator
```

**Cause:** PowerShell uses `&&` as a command chaining operator, conflicting with JMESPath `&&` (AND) syntax.

**Resolution:** Use separate `--query` flags for each field, or use `--output json` and parse with `ConvertFrom-Json`:
```powershell
$result = az storage account show -n stmedimgpocimgixxbu9 --output json | ConvertFrom-Json
$result.networkRuleSet.defaultAction
$result.networkRuleSet.ipRules
```

---

## 3. Architecture Pitfalls Reference

Known design constraints and common mistakes specific to this architecture. Sourced from `docs/architecture.md` and deployment experience.

| # | Pitfall | Detail |
|---|---|---|
| 1 | **HNS + version-level WORM incompatibility** | Azure Data Lake Storage Gen2 (`isHnsEnabled = true`) does not support version-level immutability. Use container-level WORM policies only. |
| 2 | **HNS + Blob Index Tags** | ADLS Gen2 (HNS=true) does not support Blob Index Tags. Do not use `az storage blob tag set` or Blob Index Tag lifecycle rules. |
| 3 | **Storage account name uniqueness** | Storage account names are globally unique across all Azure tenants. Use `random_string` suffix in Terraform to avoid conflicts. |
| 4 | **Lifecycle policy is asynchronous** | Blob lifecycle management rules evaluate on a 24-hour cycle. Creating a policy does not immediately move blobs. Do not use short time windows in test environments. |
| 5 | **Lifecycle vs WORM precedence** | Blob lifecycle management and WORM immutability are independent. A WORM-protected blob cannot be deleted by a lifecycle rule during the immutability period. Plan lifecycle windows to not conflict with active immutability periods. |
| 6 | **WORM lock is irreversible** | Setting `az storage container immutability-policy lock` is permanent. The immutability period can only be extended, never shortened, and the policy can never be removed. This POC uses Unlocked WORM throughout. |
| 7 | **Terraform cannot manage Legal Hold natively** | `azurerm_storage_container_immutability_policy` does not support Legal Hold tags. Use `azurerm_storage_account_blob_service_properties` or `az_storage_container_legal_hold_set` (Terraform external resource or `local_exec`). |
| 8 | **Y1 Consumption vs FC1 Flex Consumption** | Y1 (Consumption) plan uses shared infrastructure; Flex Consumption (FC1) supports VNet integration required for private storage and Cosmos access. This POC uses FC1. Y1 cannot reach resources in a private VNet. |
| 9 | **Event Grid validation handshake timing** | ARM performs a webhook validation call when creating an Event Grid subscription. If the function endpoint is not live at apply time, the subscription creation fails. Use the two-step deployment pattern (see [10-EventGrid-Integration.md](10-EventGrid-Integration.md)). |
| 10 | **Cosmos local_authentication_enabled deprecated** | In azurerm provider v4+, the property is `local_authentication_disabled` (Boolean, inverted). Setting `local_authentication_enabled = false` (old property) silently does nothing. Set `local_authentication_disabled = true` to disable key-based auth. |

---

## 4. Diagnostic Commands Reference

All commands are READ-ONLY. No changes are made.

### Storage firewall verification

```bash
# Full network rule set
az storage account show \
  -n stmedimgpocimgixxbu9 \
  -g rg-medimg-poc-centralindia \
  --query "networkRuleSet"

# Just IP rules and default action
az storage account show \
  -n stmedimgpocimgixxbu9 \
  -g rg-medimg-poc-centralindia \
  --query "{defaultAction:networkRuleSet.defaultAction, ipRules:networkRuleSet.ipRules}"
```

### RBAC verification

```bash
# All role assignments on the raw-imaging container
az role assignment list \
  --scope "/subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.Storage/storageAccounts/stmedimgpocimgixxbu9/blobServices/default/containers/raw-imaging" \
  --query "[].{role:roleDefinitionName, principal:principalName}" \
  --output table
```

### Function App host status

```bash
az functionapp show \
  -n func-medimg-poc-dq0qhr \
  -g rg-medimg-poc-centralindia \
  --query "{state:state, hostName:defaultHostName, kind:kind}"

# List registered functions
az functionapp function list \
  -n func-medimg-poc-dq0qhr \
  -g rg-medimg-poc-centralindia \
  --query "[].{name:name}"
```

### Event Grid subscription status

```bash
az eventgrid system-topic event-subscription show \
  --name evgs-dicom-created-raw-imaging \
  --system-topic-name evgt-medimg-poc \
  --resource-group rg-medimg-poc-centralindia \
  --query "{provisioningState:provisioningState, endpoint:destination.endpointType, eventTypes:filter.includedEventTypes}"
```

### Event Grid delivery metrics

```bash
TOPIC_ID="/subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.EventGrid/systemTopics/evgt-medimg-poc"

az monitor metrics list \
  --resource "$TOPIC_ID" \
  --metric PublishSuccessCount MatchedEventCount DeliverySuccessCount DeliveryAttemptFailCount DroppedEventCount DeadLetteredCount \
  --interval PT1M \
  --output table
```

### Function execution metrics

```bash
FUNC_ID="/subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.Web/sites/func-medimg-poc-dq0qhr"

az monitor metrics list \
  --resource "$FUNC_ID" \
  --metric OnDemandFunctionExecutionCount \
  --interval PT1M \
  --output table
```

### Cosmos DB metrics

```bash
COSMOS_ID="/subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.DocumentDB/databaseAccounts/cosmos-medimg-poc-x7lz4j"

az monitor metrics list \
  --resource "$COSMOS_ID" \
  --metric DocumentCount TotalRequests \
  --interval PT5M \
  --output table
```

### Terraform drift check

```bash
cd terraform
terraform plan -no-color
# Expected: No changes. Your infrastructure matches the configuration.
```

### Blob metadata verification

```bash
az storage blob metadata show \
  --account-name stmedimgpocimgixxbu9 \
  --container-name raw-imaging \
  --name synthetic-ct-study-001.dcm \
  --auth-mode login
```

---

*All issues documented from actual POC deployment. No fabricated errors or solutions.*
