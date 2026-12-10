variable "workspace_name" {
  description = "Planned Log Analytics Workspace name."
  type        = string
}

variable "workbook_name" {
  description = "Planned Azure Monitor Workbook display/resource name."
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

variable "tags" {
  description = "Resource tags."
  type        = map(string)
  default     = {}
}
