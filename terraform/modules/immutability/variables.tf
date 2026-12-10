variable "resource_group_name" {
  description = "Resource Group containing the Storage Account."
  type        = string
}

variable "storage_account_name" {
  description = "Storage Account name."
  type        = string
}

variable "lock_policies" {
  description = "IRREVERSIBLE when true: keep false unless explicitly approved to permanently lock time-based WORM policies."
  type        = bool
  default     = false
}

variable "time_based_containers" {
  description = "Map of container name to { container_id, retention_days } for container-level time-based WORM."
  type = map(object({
    container_id   = string
    retention_days = number
  }))
  default = {}
}

variable "legal_hold_containers" {
  description = "Map of container name to list of synthetic Legal Hold tags (max 200 tags, 3-23 alphanumeric chars each)."
  type        = map(list(string))
  default     = {}
}
