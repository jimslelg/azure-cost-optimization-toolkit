terraform {
  required_version = ">= 1.5.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 3.110, < 4.0"
    }
  }

  # State defaults to local for toolkit evaluation. For team use, move it to
  # Azure Storage:
  #   backend "azurerm" {}
  # and initialize with: terraform init -backend-config=backend.hcl
}

provider "azurerm" {
  features {}
}
