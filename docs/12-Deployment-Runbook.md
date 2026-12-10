# 12 – Deployment Runbook

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale
**Date:** 2026-11-27
**Status:** ✅ All 7 phases successfully deployed
**Index:** [← docs/README.md](README.md)

---

> [!CAUTION]
> Commands marked **[DESTRUCTIVE]** permanently delete Azure resources. Commands marked **[INFRASTRUCTURE-CREATING]** provision billable Azure resources. Commands marked **[READ-ONLY]** make no changes.

---

## Table of Contents

1. [Prerequisites](#1-prerequisites)
2. [Phase 1 – Repository and Environment Setup](#2-phase-1--repository-and-environment-setup)
3. [Phase 2 – Terraform Initialisation](#3-phase-2--terraform-initialisation)
4. [Phase 3 – Core Infrastructure](#4-phase-3--core-infrastructure)
5. [Phase 4 – Storage Containers and Lifecycle](#5-phase-4--storage-containers-and-lifecycle)
6. [Phase 5 – WORM and Legal Hold](#6-phase-5--worm-and-legal-hold)
7. [Phase 6 – Function App and Code Deployment](#7-phase-6--function-app-and-code-deployment)
8. [Phase 7 – Event Grid Subscription](#8-phase-7--event-grid-subscription)
9. [E2E Test Procedure](#9-e2e-test-procedure)
10. [Terraform Destroy](#10-terraform-destroy)

---

## 1. Prerequisites

### Tools required

| Tool | Minimum version | Install |
|---|---|---|
| Azure CLI | 2.60+ | [docs.microsoft.com/cli/azure](https://docs.microsoft.com/cli/azure) |
| Terraform | 1.9.0+ | [developer.hashicorp.com/terraform](https://developer.hashicorp.com/terraform) |
| Python | 3.11 | [python.org](https://python.org) |
| PowerShell | 5.1+ (Windows) | Built-in on Windows 10/11 |

### Azure prerequisites

| Requirement | Detail |
|---|---|
| **Subscription** | `634797e9-e825-4199-b9c1-40fc24dc3400` (Azure subscription 1) |
| **Entra account** | Owner or Contributor on subscription + User Access Administrator |
| **Resource providers registered** | Microsoft.Storage, Microsoft.Web, Microsoft.DocumentDB, Microsoft.EventGrid, Microsoft.Network, Microsoft.Insights, Microsoft.ManagedIdentity, Microsoft.OperationalInsights |

### Register resource providers (READ-ONLY once done)

```bash
# [READ-ONLY] Check registration status
az provider list --query "[?registrationState=='Registered'].namespace" --output table
```

```bash
# [INFRASTRUCTURE-CREATING] Register if missing
az provider register --namespace Microsoft.Storage
az provider register --namespace Microsoft.Web
az provider register --namespace Microsoft.DocumentDB
az provider register --namespace Microsoft.EventGrid
az provider register --namespace Microsoft.Network
az provider register --namespace Microsoft.Insights
az provider register --namespace Microsoft.ManagedIdentity
az provider register --namespace Microsoft.OperationalInsights
```

### Configure terraform.tfvars

```bash
# Copy the example and edit
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

Edit `terraform/terraform.tfvars`:

```hcl
location                                   = "centralindia"
resource_prefix                            = "medimg"
environment                                = "poc"
enable_eventgrid_function_subscription     = false   # Set true only after function code deployed
worm_lock_policies                         = false   # WARNING: setting true is IRREVERSIBLE
```

> [!CAUTION]
> Never set `worm_lock_policies = true` unless you are ready to permanently lock WORM policies. A locked WORM policy cannot be removed or reduced. This POC uses `false` throughout.

---

## 2. Phase 1 – Repository and Environment Setup

### 1.1 Authenticate to Azure

```bash
# [READ-ONLY] Sign in
az login

# [READ-ONLY] Verify active subscription
az account show --query "{subscriptionId:id, name:name, state:state}"

# [READ-ONLY] Set subscription if needed
az account set --subscription "634797e9-e825-4199-b9c1-40fc24dc3400"
```

### 1.2 Verify tools

```bash
# [READ-ONLY]
az --version
terraform --version
python --version
```

---

## 3. Phase 2 – Terraform Initialisation

### 2.1 Initialise providers

```bash
cd terraform

# [READ-ONLY] Format and validate
terraform fmt -recursive
terraform validate

# [INFRASTRUCTURE-CREATING] Initialise — downloads providers
terraform init
```

Expected provider versions after init:
- `registry.terraform.io/hashicorp/azurerm` = `4.81.0`
- `registry.terraform.io/hashicorp/random` = `3.9.1`

### 2.2 Verify provider configuration

```hcl
# providers.tf — key settings
provider "azurerm" {
  resource_provider_registrations = "none"   # prevents Terraform from auto-registering providers (avoids plan hang)
  subscription_id = var.subscription_id
  features {}
}
```

> [!IMPORTANT]
> `resource_provider_registrations = "none"` is required. Without it, Terraform attempts to register all providers during plan, causing 60+ second hangs and potential permission errors.

---

## 4. Phase 3 – Core Infrastructure

Provisions: Resource Group, VNet, Subnet, Storage Accounts (imaging + function host), UAMI, Cosmos DB account + database + container, RBAC assignments.

```bash
cd terraform

# [READ-ONLY] Review the plan
terraform plan -out=tfplan

# [INFRASTRUCTURE-CREATING] Apply
terraform apply "tfplan"
```

Expected output includes:
- `azurerm_resource_group.main`
- `azurerm_storage_account.imaging` (stmedimgpocimgixxbu9)
- `azurerm_storage_account.function_host` (stmedimgpocfndq0qhr)
- `azurerm_cosmosdb_account.main` (cosmos-medimg-poc-x7lz4j)
- `azurerm_user_assigned_identity.func` (id-medimg-poc-func)
- VNet and Subnet resources

### 3.1 Verify core resources

```bash
# [READ-ONLY]
az storage account show -n stmedimgpocimgixxbu9 --query "{sku:sku.name, kind:kind, hns:isHnsEnabled}"
az cosmosdb show -n cosmos-medimg-poc-x7lz4j -g rg-medimg-poc-centralindia --query "{kind:kind, serverless:capabilities}"
```

---

## 5. Phase 4 – Storage Containers and Lifecycle

Provisions: 7 storage containers, blob lifecycle management policy.

```bash
cd terraform

# [READ-ONLY]
terraform plan -out=tfplan

# [INFRASTRUCTURE-CREATING]
terraform apply "tfplan"
```

Expected containers created:
`raw-imaging`, `hot-archive`, `cold-archive`, `compliance-hold`, `rehydration-test`, `archive-demo`, `worm-poc`

### 4.1 Verify containers

```bash
# [READ-ONLY]
az storage container list --account-name stmedimgpocimgixxbu9 --auth-mode login --query "[].name" --output tsv
```

> [!NOTE]
> Lifecycle management policies are applied asynchronously. The policy definition is created immediately by Terraform, but Azure applies rules on a daily evaluation cycle. Do not expect immediate tier transitions.

---

## 6. Phase 5 – WORM and Legal Hold

Provisions: Immutability policies on `worm-poc` and `compliance-hold` containers; Legal Hold tag on `compliance-hold`.

```bash
cd terraform

# [READ-ONLY]
terraform plan -out=tfplan

# [INFRASTRUCTURE-CREATING]
terraform apply "tfplan"
```

### 5.1 Verify WORM and Legal Hold

```bash
# [READ-ONLY] Verify immutability policy on worm-poc
az storage container immutability-policy show \
  --account-name stmedimgpocimgixxbu9 \
  --container-name worm-poc

# [READ-ONLY] Verify Legal Hold on compliance-hold
az storage container legal-hold show \
  --account-name stmedimgpocimgixxbu9 \
  --container-name compliance-hold
```

> [!CAUTION]
> Do NOT run `az storage container immutability-policy lock` or set `worm_lock_policies = true` in terraform.tfvars. Locking WORM is irreversible — the policy cannot be removed or shortened for the lifetime of the storage account. This POC intentionally keeps WORM in Unlocked state.

---

## 7. Phase 6 – Function App and Code Deployment

### 6.1 Provision Function App infrastructure

Provisions: Flex Consumption Function App, Event Grid System Topic, App Service Plan (Flex Consumption FC1).

```bash
cd terraform

# [READ-ONLY]
terraform plan -out=tfplan

# [INFRASTRUCTURE-CREATING]
terraform apply "tfplan"
```

### 6.2 Verify Function App host is running

```bash
# [READ-ONLY]
az functionapp show -n func-medimg-poc-dq0qhr -g rg-medimg-poc-centralindia \
  --query "{state:state, hostName:defaultHostName}"
```

Expected: `state: Running`

### 6.3 Deploy function code

```powershell
# [INFRASTRUCTURE-CREATING] Create Python virtual environment and install dependencies
cd functions
python -m venv .venv
.venv\Scripts\python.exe -m pip install -r requirements.txt

# [INFRASTRUCTURE-CREATING] Package function code into a zip
Compress-Archive -Path . -DestinationPath deploy_package.zip -Force

cd ..
```

```bash
# [INFRASTRUCTURE-CREATING] Deploy zip to Function App
az functionapp deployment source config-zip \
  -g rg-medimg-poc-centralindia \
  -n func-medimg-poc-dq0qhr \
  --src functions/deploy_package.zip \
  --build-remote true \
  --timeout 300
```

### 6.4 Verify function registration

```bash
# [READ-ONLY]
az functionapp function list \
  -g rg-medimg-poc-centralindia \
  -n func-medimg-poc-dq0qhr \
  --query "[].{name:name, language:language}"
```

Expected output:
```json
[{"name": "DicomMetadataProcessor", "language": "python"}]
```

> [!NOTE]
> `func` CLI is not required. Code deployment uses `az functionapp deployment source config-zip`. Do not use `func azure functionapp publish` unless `func` is confirmed in PATH.

---

## 8. Phase 7 – Event Grid Subscription

Event Grid subscription is created separately after function code is deployed to ensure the ARM validation handshake succeeds.

### 7.1 Enable subscription in tfvars

Edit `terraform/terraform.tfvars`:

```hcl
enable_eventgrid_function_subscription = true
```

### 7.2 Plan and verify (one resource only)

```bash
cd terraform

# [READ-ONLY]
terraform plan -out=tfplan
```

Expected plan output:
```
Plan: 1 to add, 0 to change, 0 to destroy.
```

The single resource to be created:
```
# azurerm_eventgrid_system_topic_event_subscription.dicom_created[0] will be created
```

**STOP and verify before applying.** Confirm:
- Plan shows exactly 1 to add, 0 to change, 0 to destroy
- The resource is `azurerm_eventgrid_system_topic_event_subscription.dicom_created[0]`

### 7.3 Apply

```bash
# [INFRASTRUCTURE-CREATING]
terraform apply "tfplan"
```

### 7.4 Verify subscription

```bash
# [READ-ONLY]
az eventgrid system-topic event-subscription show \
  --name evgs-dicom-created-raw-imaging \
  --system-topic-name evgt-medimg-poc \
  --resource-group rg-medimg-poc-centralindia \
  --query "{provisioningState:provisioningState, endpoint:destination.endpointType}"
```

Expected: `provisioningState: Succeeded`

```bash
# [READ-ONLY] Verify Terraform output
cd terraform
terraform output eventgrid_subscription_enabled
```

Expected: `true`

---

## 9. E2E Test Procedure

> [!IMPORTANT]
> This section requires temporary access changes. All changes must be rolled back immediately after testing. Follow the rollback procedure exactly.

### 9.1 Generate synthetic DICOM fixture

```bash
# [READ-ONLY]
cd d:\DevOps\azure-medical-imaging-poc
python -c "
import sys; sys.path.insert(0, 'functions')
from test_dicom_processor import build_synthetic_dicom_bytes
import pydicom, io
data = build_synthetic_dicom_bytes()
ds = pydicom.dcmread(io.BytesIO(data))
print('PatientID:', ds.PatientID)
print('Modality:', ds.Modality)
"
```

The pre-generated fixture is at: `test-fixtures/synthetic-ct-study-001.dcm` (544 bytes, SHA-256: `4A2DE7BDA920FF4A60C266EDD82EA8250ABB4E38D3EE85BE2270A1EBC7FF8717`)

### 9.2 Verify identity

```bash
# [READ-ONLY] Verify signed-in user object ID
az ad signed-in-user show --query id --output tsv
```

Expected: `2817befc-52c4-46c4-b17e-937ca8b48550`

If the object ID does not match, **STOP**. Do not proceed.

### 9.3 Assign temporary RBAC (container-scoped)

```bash
# [INFRASTRUCTURE-CREATING] Assign container-scoped Storage Blob Data Contributor
az role assignment create \
  --role "Storage Blob Data Contributor" \
  --assignee "2817befc-52c4-46c4-b17e-937ca8b48550" \
  --scope "/subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.Storage/storageAccounts/stmedimgpocimgixxbu9/blobServices/default/containers/raw-imaging"
```

### 9.4 Add temporary firewall allowlist

```bash
# [INFRASTRUCTURE-CREATING] Add workstation IP /32 to storage firewall
# Replace <YOUR_PUBLIC_IP> with the result of: Invoke-RestMethod https://api.ipify.org
az storage account network-rule add \
  --account-name stmedimgpocimgixxbu9 \
  --resource-group rg-medimg-poc-centralindia \
  --ip-address "<YOUR_PUBLIC_IP>/32"
```

Discover your public IP:
```powershell
# [READ-ONLY]
Invoke-RestMethod https://api.ipify.org
```

### 9.5 Upload synthetic DICOM

```bash
# [INFRASTRUCTURE-CREATING] Upload using Entra ID auth (no keys/SAS)
az storage blob upload \
  --account-name stmedimgpocimgixxbu9 \
  --container-name raw-imaging \
  --name synthetic-ct-study-001.dcm \
  --file test-fixtures/synthetic-ct-study-001.dcm \
  --auth-mode login \
  --overwrite false
```

### 9.6 Verify E2E processing

```bash
# [READ-ONLY] Check blob exists and read metadata
az storage blob show \
  --account-name stmedimgpocimgixxbu9 \
  --container-name raw-imaging \
  --name synthetic-ct-study-001.dcm \
  --auth-mode login \
  --query "{etag:properties.etag, lastModified:properties.lastModified}"

az storage blob metadata show \
  --account-name stmedimgpocimgixxbu9 \
  --container-name raw-imaging \
  --name synthetic-ct-study-001.dcm \
  --auth-mode login
```

Expected blob metadata after function processing:
```json
{
  "dicom_processed": "true",
  "dicom_processed_etag": "<ETag of upload>",
  "modality": "CT",
  "acquisition_date": "2026-11-27",
  "lifecycle_managed": "true"
}
```

```bash
# [READ-ONLY] Check Event Grid delivery metrics (wait 1-2 minutes after upload)
az monitor metrics list \
  --resource /subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.EventGrid/systemTopics/evgt-medimg-poc \
  --metric DeliverySuccessCount MatchedEventCount \
  --interval PT1M \
  --output table

# [READ-ONLY] Check Function execution count
az monitor metrics list \
  --resource /subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.Web/sites/func-medimg-poc-dq0qhr \
  --metric OnDemandFunctionExecutionCount \
  --interval PT1M \
  --output table
```

### 9.7 MANDATORY ROLLBACK — execute immediately after verification

```bash
# [DESTRUCTIVE] Remove temporary firewall rule
az storage account network-rule remove \
  --account-name stmedimgpocimgixxbu9 \
  --resource-group rg-medimg-poc-centralindia \
  --ip-address "<YOUR_PUBLIC_IP>"

# [DESTRUCTIVE] Remove temporary RBAC assignment
# First get the assignment ID
az role assignment list \
  --assignee "2817befc-52c4-46c4-b17e-937ca8b48550" \
  --scope "/subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.Storage/storageAccounts/stmedimgpocimgixxbu9/blobServices/default/containers/raw-imaging" \
  --query "[].id" --output tsv

# Then delete it
az role assignment delete \
  --assignee "2817befc-52c4-46c4-b17e-937ca8b48550" \
  --role "Storage Blob Data Contributor" \
  --scope "/subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.Storage/storageAccounts/stmedimgpocimgixxbu9/blobServices/default/containers/raw-imaging"
```

### 9.8 Verify rollback

```bash
# [READ-ONLY] Confirm firewall is restored
az storage account show -n stmedimgpocimgixxbu9 -g rg-medimg-poc-centralindia \
  --query "{defaultAction:networkRuleSet.defaultAction, ipRules:networkRuleSet.ipRules}"
```

Expected: `defaultAction: Deny`, `ipRules: []`

```bash
# [READ-ONLY] Confirm RBAC is removed
az role assignment list \
  --assignee "2817befc-52c4-46c4-b17e-937ca8b48550" \
  --scope "/subscriptions/634797e9-e825-4199-b9c1-40fc24dc3400/resourceGroups/rg-medimg-poc-centralindia/providers/Microsoft.Storage/storageAccounts/stmedimgpocimgixxbu9/blobServices/default/containers/raw-imaging" \
  --query "[]" --output tsv
```

Expected: empty output (no assignments)

```bash
# [READ-ONLY] Verify no Terraform drift
cd terraform
terraform plan -no-color
```

Expected: `No changes. Your infrastructure matches the configuration.`

---

## 10. Terraform Destroy

> [!CAUTION]
> **[DESTRUCTIVE]** `terraform destroy` permanently deletes all Azure resources in this Terraform state. All storage data, Cosmos documents, and infrastructure will be removed. This cannot be undone.

> [!NOTE]
> `terraform destroy` succeeds because WORM policies are **Unlocked** (`worm_lock_policies = false`). If WORM were locked, destroy would fail — immutability policies on locked containers cannot be removed.

```bash
cd terraform

# [READ-ONLY] Review what will be destroyed
terraform plan -destroy -out=destroy-plan

# [DESTRUCTIVE] Destroy all resources
terraform apply "destroy-plan"
```

Confirm all 29 resources are destroyed. Verify in Azure portal that `rg-medimg-poc-centralindia` is empty or deleted.

---

*All commands verified against actual deployment. Phases 1–7 successfully deployed 2026-11-27.*
