output "time_based_policy_ids" {
  description = "Map of container name to Azure container immutability policy resource ID."
  value       = { for k, v in azurerm_storage_container_immutability_policy.time_based : k => v.id }
}

output "time_based_policies" {
  description = "Summary of configured container-level time-based WORM retention policies."
  value = {
    for k, v in azurerm_storage_container_immutability_policy.time_based : k => {
      retention_days = v.immutability_period_in_days
      locked         = v.locked
    }
  }
}

output "legal_hold_assignments" {
  description = "Configured container-level Legal Hold tags."
  value = {
    for k, v in terraform_data.legal_hold : k => v.output.tags
  }
}

output "status" {
  description = "Immutability module implementation status."
  value       = "implemented-phase-5"
}
