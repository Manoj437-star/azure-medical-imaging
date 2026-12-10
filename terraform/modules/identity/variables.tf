variable "name" {
  description = "User-Assigned Managed Identity name."
  type        = string
}

variable "resource_group_name" {
  description = "Target Resource Group name."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "imaging_storage_account_id" {
  description = "Resource ID of the medical imaging ADLS Gen2 Storage Account."
  type        = string
}

variable "func_host_storage_account_id" {
  description = "Resource ID of the dedicated Function Host Storage Account."
  type        = string
}

variable "tags" {
  description = "Resource tags."
  type        = map(string)
  default     = {}
}
