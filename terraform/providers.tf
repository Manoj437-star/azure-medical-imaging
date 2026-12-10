terraform {
  required_version = ">= 1.9.0, < 2.0.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "azurerm" {
  # Provide via ARM_SUBSCRIPTION_ID, TF_VAR_subscription_id, or terraform.tfvars (never hardcode).
  subscription_id = var.subscription_id

  # All required RPs were verified Registered in Phase 1; skip scanning 40+ unused RPs on plan/apply.
  resource_provider_registrations = "none"

  features {
    resource_group {
      prevent_deletion_if_contains_resources = false
    }
  }
}
