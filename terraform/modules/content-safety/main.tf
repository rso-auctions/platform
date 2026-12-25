terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
  }
}

# Azure AI Content Safety: says whether an image shows violence, sexual content, hate or self-harm.
resource "azurerm_cognitive_account" "this" {
  name                  = var.name
  resource_group_name   = var.resource_group_name
  location              = var.location
  kind                  = "ContentSafety"
  sku_name              = var.sku
  custom_subdomain_name = var.name
  tags                  = var.tags
}
