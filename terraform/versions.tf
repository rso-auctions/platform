terraform {
  required_version = ">= 1.17"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.7"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }
}

# The account comes from `az login`, the subscription from ARM_SUBSCRIPTION_ID, so neither is in the repository.
provider "azurerm" {
  features {
    resource_group {
      # Azure adds things of its own to the group (an alert rule for Application Insights). The group is only for this
      # project, so destroy may take them along.
      prevent_deletion_if_contains_resources = false
    }
  }

  # A subscription can use a service only after registering it once; since version 5 the provider registers only these.
  resource_providers_to_register = [
    "Microsoft.CognitiveServices",
    "Microsoft.EventGrid",
    "microsoft.insights",
    "Microsoft.OperationalInsights",
    "Microsoft.Storage",
    "Microsoft.Web",
  ]
}
