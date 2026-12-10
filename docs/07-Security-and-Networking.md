# 07 – Security and Networking

**Project:** Enterprise Lifecycle Management for Azure Blob Storage – Medical Imaging at Scale (POC)
**Date:** 2026-11-27
**Back to:** [docs/README.md](./README.md)

---

## 1. Security Model Overview

This POC implements a **zero-secret, least-privilege, network-isolated** security architecture:

```mermaid
flowchart LR
    subgraph Identity["Identity & Access"]
        UAMI["User-Assigned MI\nid-medimg-poc-func\nClientId: 2b0ab27c-..."]
        RBAC["Azure RBAC\n5 role assignments\n(no Shared Key or conn strings)"]
    end

    subgraph Network["Network Isolation"]
        FW["Storage Firewall\ndefaultAction=Deny\nipRules=[]"]
        VNET["VNet + Service Endpoints\nsnet-medimg-poc-func\n10.20.1.0/24"]
        COSMOSVNET["Cosmos DB VNet Filter\nonly snet-medimg-poc-func"]
    end

    subgraph Encryption["Encryption"]
        TLS["TLS 1.2 minimum\nHTTPS-only on all endpoints"]
        MSK["Microsoft-Managed Keys\n(CMK not deployed in POC)"]
    end

    subgraph PHI["PHI Protection"]
        LOG["PatientID NEVER logged\nsop_sha256 prefix only"]
        CLASS["dataClassification=\nSynthetic-Non-PHI"]
    end

    UAMI --> RBAC
    RBAC --> FW
    FW --> VNET
    VNET --> COSMOSVNET
```

---

## 2. User-Assigned Managed Identity

| Property | Value |
|---|---|
| Name | `id-medimg-poc-func` |
| Client ID | `2b0ab27c-587b-4510-a73a-ee03de3a2c3f` |
| Principal ID | `1dded4c7-81e9-4729-a0ac-39e9bb042ad5` |
| Assigned to | `func-medimg-poc-dq0qhr` (UserAssigned identity type) |
| Authentication method | `ManagedIdentityCredential(client_id=...)` in Python |
| Terraform resource | `module.identity.azurerm_user_assigned_identity.func` |

The Function App never uses passwords, connection strings, or Shared Keys to authenticate to Azure Storage or Cosmos DB. All credentials flow exclusively through the Managed Identity token exchange.

---

## 3. RBAC Role Assignments

| Principal | Role | Scope | Purpose |
|---|---|---|---|
| `id-medimg-poc-func` | **Storage Blob Data Contributor** | `stmedimgpocimgixxbu9` (account-level) | Read DICOM blob content; write `x-ms-meta-*` lifecycle metadata. WORM still blocks overwrite/delete even with Contributor. |
| `id-medimg-poc-func` | **Storage Blob Data Owner** | `stmedimgpocfndq0qhr` (account-level) | Full blob control for Function host locks, secrets container, and checkpoint management. |
| `id-medimg-poc-func` | **Storage Queue Data Contributor** | `stmedimgpocfndq0qhr` (account-level) | Function host queue operations (trigger bindings). |
| `id-medimg-poc-func` | **Storage Table Data Contributor** | `stmedimgpocfndq0qhr` (account-level) | Function host table operations (distributed locks, checkpoints). |
| `id-medimg-poc-func` | **Cosmos DB Built-in Data Contributor** (`00000000-0000-0000-0000-000000000002`) | `cosmos-medimg-poc-x7lz4j` (account-level) | Create, read, and update Cosmos DB SQL documents in `DicomMetadata`. |

> [!NOTE]
> `Storage Blob Data Contributor` was chosen over `Storage Blob Data Owner` on the imaging account because the Function only needs to read blobs and set metadata — not manage container-level permissions. WORM policies prevent deletion/overwrite regardless of RBAC role level.

---

## 4. Storage Account Firewall

### 4.1 Imaging Account (`stmedimgpocimgixxbu9`) — Current State

```json
{
  "defaultAction": "Deny",
  "ipRules": [],
  "bypass": "Logging, Metrics, AzureServices",
  "virtualNetworkRules": [
    {
      "virtualNetworkResourceId": ".../subnets/snet-medimg-poc-func",
      "state": "Succeeded"
    }
  ]
}
```

**Verified post-rollback (2026-11-27T16:48Z):** `ipRules: []`, `defaultAction: Deny`, VNet rule `snet-medimg-poc-func` state `Succeeded`.

### 4.2 Function Host Storage (`stmedimgpocfndq0qhr`) — Current State

Same firewall configuration: `defaultAction=Deny`, `ipRules=[]`, VNet rule for `snet-medimg-poc-func`.

### 4.3 Temporary Test Access (Completed and Rolled Back)

During Phase 7 E2E testing on 2026-11-27, temporary access was granted and then **fully revoked**:

| Temporary Change | Purpose | Rollback Action | Verified |
|---|---|---|---|
| Firewall IP `106.219.209.62/32` added to `stmedimgpocimgixxbu9` | Allow workstation to upload synthetic DICOM | `az storage account network-rule remove --ip-address 106.219.209.62` | ✅ `ipRules: []` confirmed |
| Container-scoped RBAC `d54ddee6-d3ae-42fc-b578-a0be4a36458c` (`Storage Blob Data Contributor` on `raw-imaging` for principal `2817befc-52c4-46c4-b17e-937ca8b48550`) | Authorise workstation upload via `--auth-mode login` | `az role assignment delete --ids <id>` | ✅ Scope query returns `[]` |

**Rollback procedure for future reference:**

```powershell
# 1. Remove temporary firewall IP
az storage account network-rule remove `
  -g rg-medimg-poc-centralindia `
  --account-name stmedimgpocimgixxbu9 `
  --ip-address <YOUR_IP>

# 2. Delete temporary RBAC assignment
az role assignment delete --ids "<full-role-assignment-resource-id>"

# 3. Verify firewall restored
az storage account show `
  -g rg-medimg-poc-centralindia `
  -n stmedimgpocimgixxbu9 `
  --query "{defaultAction:networkRuleSet.defaultAction,ipRules:networkRuleSet.ipRules}" `
  -o json
# Expected: {"defaultAction": "Deny", "ipRules": []}

# 4. Verify RBAC removed
az role assignment list `
  --scope ".../containers/raw-imaging" `
  -o json
# Expected: []
```

---

## 5. VNet and Networking

### 5.1 Network Topology

```
vnet-medimg-poc (10.20.0.0/16, centralindia)
└── snet-medimg-poc-func (10.20.1.0/24)
    ├── Delegation: Microsoft.App/environments  ← Required for Flex Consumption FC1
    ├── Service Endpoint: Microsoft.Storage     ← Enables VNet rule on storage accounts
    └── Service Endpoint: Microsoft.AzureCosmosDB ← Enables VNet rule on Cosmos DB
```

### 5.2 Why Service Endpoints vs. Private Endpoints

| Feature | Service Endpoints (deployed) | Private Endpoints (not deployed) |
|---|---|---|
| Traffic routing | Azure backbone, but exits through storage public endpoint | Fully private within Azure VNet; no public endpoint exposure |
| Cost | Free | ~\$7–10/month per endpoint |
| DNS resolution | Public DNS names; storage accessible by IP | Private DNS zones; public DNS blocked |
| Production suitability | Adequate for POC | Required for HIPAA/production |

### 5.3 Subnet Delegation

`Microsoft.App/environments` delegation is **required** for Flex Consumption (FC1) Function Apps to integrate with a VNet subnet. This is the same delegation as Azure Container Apps environments. Without this delegation, Terraform reports a validation error.

---

## 6. Cosmos DB Network Security

```hcl
resource "azurerm_cosmosdb_account" "imaging" {
  local_authentication_enabled      = false   # Entra-only; no connection strings/keys
  is_virtual_network_filter_enabled = true
  network_acl_bypass_for_azure_services = true

  virtual_network_rule {
    id = azurerm_subnet.func_integration.id
  }
}
```

| Control | Setting | Effect |
|---|---|---|
| `local_authentication_enabled = false` | Disables Shared Key/connection string auth | Only Managed Identity (Entra ID) can authenticate; no connection string exposure possible |
| `is_virtual_network_filter_enabled = true` | Enables VNet ACL | Only traffic from `snet-medimg-poc-func` reaches the data plane |
| `public_network_access_enabled = true` | Public endpoint present | Required for IP/VNet rule evaluation without Private Endpoints; VNet filter blocks all non-subnet traffic |

**Verified behaviour:** Direct workstation access to Cosmos DB returned `403 Forbidden: Request originated from IP 106.219.209.62` — confirming VNet filter is enforced (expected and correct).

---

## 7. TLS and HTTPS Configuration

| Resource | Setting | Value |
|---|---|---|
| `stmedimgpocimgixxbu9` | `min_tls_version` | `TLS1_2` |
| `stmedimgpocimgixxbu9` | `https_traffic_only_enabled` | `true` |
| `stmedimgpocfndq0qhr` | `min_tls_version` | `TLS1_2` |
| `stmedimgpocfndq0qhr` | `https_traffic_only_enabled` | `true` |
| `func-medimg-poc-dq0qhr` | `https_only` | `true` |
| `func-medimg-poc-dq0qhr` | `webdeploy_publish_basic_authentication_enabled` | `false` |

---

## 8. Secret Management

| Aspect | Implementation |
|---|---|
| Azure credentials | Managed Identity token exchange (no passwords or keys in code or config) |
| Terraform `subscription_id` | Read from env var `ARM_SUBSCRIPTION_ID` or `terraform.tfvars` (gitignored) |
| `terraform.tfvars` | Gitignored; not committed to source control |
| Function App settings | All credentials via `AzureWebJobsStorage__credential=managedidentity`; no hardcoded account keys |
| Cosmos DB | `local_authentication_enabled=false`; `CosmosClient(credential=ManagedIdentityCredential(...))` |
| Event Grid | SystemAssigned identity on System Topic (not used for delivery in this POC) |
| `.gitignore` | Excludes `*.tfvars`, `terraform.tfstate*`, `test-fixtures/`, `*.dcm`, `.venv/`, `deploy_package.zip` |

No secrets, keys, tokens, or passwords appear anywhere in the committed codebase.

---

## 9. PHI Protection

| Control | Implementation |
|---|---|
| PatientID logging | **Never logged.** `dicom_processor.py` logs only `sop_sha256[:12]`, `modality`, `study_date`, `duplicate_cosmos` |
| Blob metadata | Non-PHI only: `acquisition_date`, `modality`, `lifecycle_managed`, `dicom_processed`, `dicom_processed_etag` |
| Cosmos document | Contains `PatientID` field (DICOM completeness) but `dataClassification=Synthetic-Non-PHI`; no production PHI |
| Test data | All testing uses `PatientID=SYNTHETIC-PATIENT-001` |
| Unit test coverage | `test_end_to_end_mocked_no_patient_id_in_logs` explicitly asserts `SYNTH-SECRET-ID-999` does not appear in logs |

---

## 10. Production Security Gaps

| Gap | Current State | Production Requirement |
|---|---|---|
| Application Insights | Not provisioned | Required for function log inspection (Flex Consumption SCM 404) |
| Private Endpoints | Service Endpoints | Full private routing (no public endpoint exposure) |
| Shared Key access | `shared_access_key_enabled=true` | Should be `false` once OAuth data-plane tooling verified |
| CMK encryption | Microsoft-managed keys | Customer-Managed Keys in Azure Key Vault (HIPAA) |
| Defender for Storage | Not enabled | Malware scanning, anomalous access alerts, threat detection |
| Diagnostic settings | Not configured | Audit trail for HIPAA § 164.312(b) |
| Azure Policy | Not live | Guardrails preventing non-compliant storage creation |

---

*Next: [08 – Terraform Infrastructure](./08-Terraform-Infrastructure.md)*
