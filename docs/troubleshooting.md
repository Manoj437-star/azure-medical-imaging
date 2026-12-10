# Troubleshooting Guide & Live Error Log

This document records actual errors encountered during implementation/deployment along with root causes and verified fixes.

---

## Live Troubleshooting Log

| ID | Phase | Error / Symptom | Root Cause | Resolution | Status |
|---|---|---|---|---|---|
| TS-001 | Phase 1 | `az version` inside restricted sandbox failed with `PermissionError: [Errno 13] Permission denied: 'C:\Users\Manoj Kumar\.azure\azureProfile.json'` | Sandbox isolates file reads outside workspace (`~\.azure`) and blocks outbound network. | Run `az` commands outside sandbox (with user approval) or directly in local PowerShell. | Resolved |
| TS-002 | Phase 1 | `func : The term 'func' is not recognized` | Azure Functions Core Tools is not installed or not in `PATH`. | Install via `winget install Microsoft.Azure.FunctionsCoreTools` before Phase 6, or deploy via `az functionapp deployment source config-zip`. | Open (Informational) |
| TS-003 | Phase 3 | `terraform plan` hung >60s with no output during `azurerm` v4.81.0 initialization | `azurerm` v4.x queries/registers default Azure Resource Providers on startup. | Added `resource_provider_registrations = "none"` in `terraform/providers.tf` after verifying all 8 required RPs are `Registered` in Phase 1. | Resolved |
| TS-004 | Phase 3 | `terraform plan` stalled at `az account get-access-token --scope https://management.azure.com/.default` | `az account get-access-token --resource https://management.azure.com/` succeeded, while `--scope https://management.azure.com/.default` stalled until the interactive Azure CLI session was refreshed. | User refreshed Azure CLI login; `az account get-access-token --scope https://management.azure.com/.default --query expiresOn -o tsv` verified `2026-11-27 14:27:14.000000`. | Resolved |
| TS-005 | Phase 3 | Leftover `.terraform.tfstate.lock.info` (`OperationTypePlan`) and 0-byte `terraform.tfstate` from cancelled run | Earlier cancelled `terraform plan` left lock metadata on disk without an active OS lock (`terraform force-unlock` reported `LocalState not locked`). | Verified no active lock existed; `terraform plan -out=tfplan` ran and succeeded cleanly (`6 to add, 0 to change, 0 to destroy`). | Resolved |
| TS-006 | Phase 6 | `azurerm_storage_account.func_host` (`stmedimgpocfndq0qhr`) failed during post-create polling and `terraform plan` refresh (`retrieving queue properties`) with `403 KeyBasedAuthenticationNotPermitted`; resource marked `(tainted)` in state | Live `stmedimgpocfndq0qhr` in Azure had `allowSharedKeyAccess = false` while non-HNS `azurerm_storage_account` refreshes `queue_properties` over the data plane. | Enabled `--allow-shared-key-access true` on `stmedimgpocfndq0qhr` (keeping `defaultAction = "Deny"`, `ipRules = []`, `defaultToOAuthAuthentication = true`, and `UserAssignedIdentity` runtime auth), ran `terraform untaint azurerm_storage_account.func_host`, and generated clean `tfplan` (`5 to add, 0 to change, 0 to destroy`). | Resolved |
| TS-007 | Phase 6 (App Deploy) | `az functionapp deployment source config-zip` exited `1` (`ERROR: Failed to fetch host key to check for function app status`); host runtime status reports `"state": "Error"` (`403 AuthenticationFailed` MAC signature mismatch on `/stmedimgpocfndq0qhr/azure-webjobs-secrets`) | `azurerm_function_app_flex_consumption` / ARM injected `AzureWebJobsStorage` containing an empty `AccountKey=` alongside `AzureWebJobsStorage__credential = managedidentity`. The Functions host evaluates `AzureWebJobsStorage` first and signs storage requests with an empty Shared Key instead of using the User-Assigned Managed Identity (`hashicorp/terraform-provider-azurerm #29149` / `Azure/azure-functions-host #12114`). | Removed only the conflicting `AzureWebJobsStorage` app setting via `az functionapp config appsettings delete`, restarted `func-medimg-poc-dq0qhr`, and added `lifecycle { ignore_changes = [app_settings["AzureWebJobsStorage"]] }` in `terraform/function.tf`. Verified `hostruntime/admin/host/status` is now `"Running"` (`extensionBundle` `4.41.2`, no errors) and `terraform plan` reports `No changes`. | Resolved |

---

## Common Azure Medical Imaging POC Pitfalls

1. **ADLS Gen2 (`is_hns_enabled = true`) + Version-Level WORM Conflict:**
   - Version-level immutability (`immutableStorageWithVersioning`) is **not supported** when Hierarchical Namespace is enabled. Use **Container-Level WORM** policies instead.
2. **ADLS Gen2 (`is_hns_enabled = true`) + Blob Index Tags Conflict:**
   - Blob Index Tags (`x-ms-tags`) are not supported with Lifecycle Management on HNS-enabled accounts. Store clinical attributes in **Blob Metadata (`x-ms-meta-*`)** and **Cosmos DB**, and enforce legal holds strictly via Azure WORM `LegalHold` APIs.
3. **Storage Account Name Uniqueness:**
   - Azure Storage Account names must be 3–24 lowercase alphanumeric characters and globally unique. We use a `random_string` suffix in Terraform.
4. **Lifecycle Management vs. WORM & HNS Empty Directories:**
   - Lifecycle policy actions run asynchronously (typically once every 24–48 hours after creation/update).
   - On ADLS Gen2 (`is_hns_enabled = true`), `delete` actions remove matching files first and clean up resulting empty directories in subsequent policy runs.
   - Lifecycle `delete` actions never bypass active container WORM retention or Legal Hold tags.
5. **Locking a 7-Year WORM Policy (`locked = true`) Irreversibility:**
   - Once `azurerm_storage_container_immutability_policy.locked = true` is applied, neither the container nor the Storage Account can be deleted via `terraform destroy` until 2555 days have elapsed for every blob in that container. Always keep `worm_lock_policies = false` in POC unless explicitly testing a dedicated disposable container/account with short retention (e.g., 1 day).
6. **Terraform Legal Hold Support:**
   - `azurerm` has no native `azurerm_storage_container_legal_hold` resource; `modules/immutability` uses `terraform_data` with Azure CLI's ARM control-plane `az storage container legal-hold set/clear`. Ensure `az` is authenticated before `terraform apply` or `terraform destroy`.
7. **Classic Consumption (`Y1`) vs. Flex Consumption (`FC1`) Storage Firewall & Managed Identity:**
   - Classic `Y1` Consumption does not support passwordless `AzureWebJobsStorage__credential = managedidentity` (uses Azure Files SMB keys) or VNet integration to reach a `default_action = "Deny"` storage account. We use **Flex Consumption (`FC1`)** with `UserAssignedIdentity` storage auth and a `Microsoft.App/environments`-delegated subnet (`service_endpoints = ["Microsoft.Storage", "Microsoft.AzureCosmosDB"]`), requiring the `Microsoft.App` resource provider to be `Registered`.
8. **Event Grid Subscription Validation Timing:**
   - `azurerm_eventgrid_system_topic_event_subscription` with `azure_function_endpoint` synchronously validates the target function endpoint at creation time. Keep `enable_eventgrid_function_subscription = false` until `functions/` code is deployed, then set `true`.
9. **Cosmos DB `local_authentication_enabled` in AzureRM v4.x:**
   - `local_authentication_disabled = true` is deprecated in `azurerm` v4.81.0; use `local_authentication_enabled = false` instead.
