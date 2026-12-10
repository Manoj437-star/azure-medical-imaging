variable "storage_account_prefix" {
  description = "Lowercase alphanumeric prefix for globally unique Storage Account naming."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{3,18}$", var.storage_account_prefix))
    error_message = "storage_account_prefix must be 3-18 lowercase alphanumeric characters to leave room for the random suffix."
  }
}

variable "resource_group_name" {
  description = "Target Resource Group name."
  type        = string
}

variable "location" {
  description = "Primary Azure region."
  type        = string
}

variable "enable_ra_grs" {
  description = "Enable RA-GRS geo-redundancy (falls back to LRS only if set false)."
  type        = bool
  default     = true
}

variable "container_names" {
  description = "List of private Blob/ADLS Gen2 containers to provision."
  type        = list(string)
  default     = ["raw-imaging", "compliance-hold", "rehydration-test"]
}

variable "shared_access_key_enabled" {
  description = "Allow Shared Key auth alongside Entra ID OAuth (set false once all data-plane tooling uses pure RBAC)."
  type        = bool
  default     = true
}

variable "network_default_action" {
  description = "Default network rule action ('Deny' restricts public network access to approved IPs and Azure services bypass)."
  type        = string
  default     = "Deny"

  validation {
    condition     = contains(["Allow", "Deny"], var.network_default_action)
    error_message = "network_default_action must be 'Allow' or 'Deny'."
  }
}

variable "allowed_ip_ranges" {
  description = "Explicitly approved public IPv4 addresses or CIDRs; empty list blocks external workstation access when default_action is 'Deny'."
  type        = list(string)
  default     = []
}

variable "virtual_network_subnet_ids" {
  description = "Authorized VNet subnet IDs (e.g., Flex Consumption integration subnet) permitted to access storage via Service Endpoint."
  type        = list(string)
  default     = []
}

variable "blob_soft_delete_days" {
  description = "Soft-delete retention window for blobs in days."
  type        = number
  default     = 7
}

variable "container_soft_delete_days" {
  description = "Soft-delete retention window for containers in days."
  type        = number
  default     = 7
}

variable "worm_retention_days" {
  description = "Container time-based WORM retention in days (applied in Phase 5)."
  type        = number
  default     = 2555
}

variable "lifecycle_cool_days" {
  description = "Days before tiering to Cool (applied in Phase 4)."
  type        = number
  default     = 180
}

variable "lifecycle_cold_days" {
  description = "Days before tiering to Cold (applied in Phase 4)."
  type        = number
  default     = 547
}

variable "lifecycle_delete_days" {
  description = "Days before automated lifecycle deletion (applied in Phase 4)."
  type        = number
  default     = 2555
}

variable "tags" {
  description = "Resource tags."
  type        = map(string)
  default     = {}
}
