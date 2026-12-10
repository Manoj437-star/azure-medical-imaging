variable "subscription_id" {
  description = "Azure Subscription ID. Leave null to read from ARM_SUBSCRIPTION_ID or supply via TF_VAR_subscription_id / terraform.tfvars."
  type        = string
  default     = null
}

variable "project_name" {
  description = "Short project identifier used in standardized Azure resource names."
  type        = string
  default     = "medimg"

  validation {
    condition     = can(regex("^[a-z0-9]{2,10}$", var.project_name))
    error_message = "project_name must be 2 to 10 lowercase alphanumeric characters."
  }
}

variable "environment" {
  description = "Deployment environment name (poc, dev, uat, prod)."
  type        = string
  default     = "poc"

  validation {
    condition     = contains(["poc", "dev", "uat", "prod"], var.environment)
    error_message = "environment must be one of: poc, dev, uat, prod."
  }
}

variable "primary_region" {
  description = "Primary Azure region (Region A) for deployment."
  type        = string
  default     = "centralindia"
}

variable "secondary_region" {
  description = "Paired secondary Azure region (Region B) for RA-GRS disaster recovery."
  type        = string
  default     = "southindia"
}

variable "owner" {
  description = "Team or owner responsible for the POC resources."
  type        = string
  default     = "l2-devops-team"
}

variable "cost_center" {
  description = "Cost center tag for billing attribution."
  type        = string
  default     = "healthcare-imaging-poc"
}

variable "compliance_scope" {
  description = "Compliance framework tag (explicitly marked as synthetic POC)."
  type        = string
  default     = "HIPAA-Aligned-POC-Synthetic"
}

variable "enable_ra_grs" {
  description = "Use Read-Access Geo-Redundant Storage (RA-GRS) for the primary medical imaging storage account."
  type        = bool
  default     = true
}

variable "worm_retention_days" {
  description = "Immutable time-based WORM retention in days (2555 days = 7 years)."
  type        = number
  default     = 2555

  validation {
    condition     = var.worm_retention_days >= 1 && var.worm_retention_days <= 146000
    error_message = "worm_retention_days must be between 1 and 146000 days."
  }
}

variable "lifecycle_cool_days" {
  description = "Days after modification before transitioning blobs from Hot to Cool tier (6 months ~ 180 days)."
  type        = number
  default     = 180
}

variable "lifecycle_cold_days" {
  description = "Days after modification before transitioning blobs from Cool to Cold tier (18 months ~ 540 days POC approximation)."
  type        = number
  default     = 540
}

variable "lifecycle_delete_days" {
  description = "Days after modification before lifecycle deletion (7 years ~ 2555 days POC approximation, subject to WORM & Legal Hold)."
  type        = number
  default     = 2555
}

variable "initial_containers" {
  description = "Initial private Blob/ADLS Gen2 containers created in Phase 3."
  type        = list(string)
  default     = ["raw-imaging", "compliance-hold", "rehydration-test"]
}

variable "additional_containers" {
  description = "Additional private containers added in Phase 4 for tiered archives and isolated Archive demo."
  type        = list(string)
  default     = ["hot-archive", "cold-archive", "archive-demo"]
}

variable "worm_containers" {
  description = "Isolated WORM demonstration container added in Phase 5."
  type        = list(string)
  default     = ["worm-poc"]
}

variable "worm_lock_policies" {
  description = "Keep false unless explicitly approved: locking a 2555-day WORM policy is irreversible and prevents container/account deletion for 7 years."
  type        = bool
  default     = false
}

variable "legal_hold_tags" {
  description = "Synthetic container-level Legal Hold tags applied to compliance-hold."
  type        = list(string)
  default     = ["CASE2026POC"]
}

variable "function_instance_memory_mb" {
  description = "Flex Consumption instance memory size in MB (2048 or 4096)."
  type        = number
  default     = 2048
}

variable "function_max_instances" {
  description = "Maximum scale-out instances for Flex Consumption Function App."
  type        = number
  default     = 40
}

variable "enable_eventgrid_function_subscription" {
  description = "Set true AFTER deploying functions/ code to the Function App so Event Grid endpoint validation succeeds."
  type        = bool
  default     = false
}

variable "shared_access_key_enabled" {
  description = "Allow Shared Key fallback alongside Entra ID OAuth (Azure Portal defaults to OAuth)."
  type        = bool
  default     = true
}

variable "network_default_action" {
  description = "Storage Account firewall default_action ('Deny' restricts public internet access except allowlisted IPs and bypassed Azure services)."
  type        = string
  default     = "Deny"
}

variable "allowed_ip_ranges" {
  description = "Explicitly approved public IPv4 addresses or CIDRs. Empty list blocks external workstation data-plane access when default_action is Deny."
  type        = list(string)
  default     = []
}

variable "blob_soft_delete_days" {
  description = "Blob soft-delete retention period in days."
  type        = number
  default     = 7
}

variable "container_soft_delete_days" {
  description = "Container soft-delete retention period in days."
  type        = number
  default     = 7
}

variable "tags" {
  description = "Additional custom tags merged onto all taggable Azure resources."
  type        = map(string)
  default     = {}
}
