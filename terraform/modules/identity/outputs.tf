output "id" {
  description = "Resource ID of the User-Assigned Managed Identity."
  value       = azurerm_user_assigned_identity.func.id
}

output "name" {
  description = "Name of the User-Assigned Managed Identity."
  value       = azurerm_user_assigned_identity.func.name
}

output "client_id" {
  description = "Client ID of the User-Assigned Managed Identity."
  value       = azurerm_user_assigned_identity.func.client_id
}

output "principal_id" {
  description = "Principal (Object) ID of the User-Assigned Managed Identity."
  value       = azurerm_user_assigned_identity.func.principal_id
}

output "status" {
  description = "Identity module implementation status."
  value       = "implemented-phase-6"
}
