terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
    azapi = {
      source = "Azure/azapi"
    }
  }
}

locals {
  # Addresses of the storage account without a key: the app signs in with its identity.
  app_settings = {
    AzureWebJobsStorage__blobServiceUri  = var.blob_endpoint
    AzureWebJobsStorage__queueServiceUri = var.queue_endpoint
    PhotosStorage__blobServiceUri        = var.blob_endpoint
    PhotosStorage__queueServiceUri       = var.queue_endpoint
  }
}

# Logs, every execution and its duration, and the number of instances.
resource "azurerm_log_analytics_workspace" "this" {
  name                = "${var.name}-logs"
  resource_group_name = var.resource_group_name
  location            = var.location
  retention_in_days   = 30
  # A runaway log cannot use up the credit.
  daily_quota_gb = 0.5
  tags           = var.tags
}

resource "azurerm_application_insights" "this" {
  name                = "${var.name}-insights"
  resource_group_name = var.resource_group_name
  location            = var.location
  workspace_id        = azurerm_log_analytics_workspace.this.id
  application_type    = "Node.JS"
  tags                = var.tags
}

# Flex Consumption: no instance runs while there is no work, and only execution is paid.
resource "azurerm_service_plan" "this" {
  name                = "${var.name}-plan"
  resource_group_name = var.resource_group_name
  location            = var.location
  os_type             = "Linux"
  sku_name            = "FC1"
  tags                = var.tags
}

resource "azurerm_function_app_flex_consumption" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  service_plan_id     = azurerm_service_plan.this.id
  https_only          = true

  runtime_name    = "node"
  runtime_version = "24"

  # Four large photos at once need over a gigabyte (README of thumbnail-function).
  instance_memory_in_mb  = 2048
  maximum_instance_count = var.max_instances

  storage_container_type      = "blobContainer"
  storage_container_endpoint  = var.package_container_url
  storage_authentication_type = "SystemAssignedIdentity"

  # The app signs in to storage with this identity, so its settings hold no key.
  identity {
    type = "SystemAssigned"
  }

  app_settings = local.app_settings

  site_config {
    application_insights_connection_string = azurerm_application_insights.this.connection_string
  }

  tags = var.tags
}

# azurerm always adds the setting AzureWebJobsStorage, a connection string without a key, and hides it when reading
# (hashicorp/terraform-provider-azurerm#33211). The host then takes it instead of the addresses above and the function
# does not start; an empty value does not help either. So the settings are written once more, without it, after every
# change of the app.
resource "azapi_resource_action" "app_settings" {
  type        = "Microsoft.Web/sites/config@2024-04-01"
  resource_id = "${azurerm_function_app_flex_consumption.this.id}/config/appsettings"
  method      = "PUT"

  body = {
    properties = merge(local.app_settings, {
      APPLICATIONINSIGHTS_CONNECTION_STRING = azurerm_application_insights.this.connection_string
    })
  }

  lifecycle {
    replace_triggered_by = [azurerm_function_app_flex_consumption.this]
  }
}

# Blob Data Owner is what the trigger asks for (it keeps leases and records of processed files). Every new photo waits
# in a queue of the host first, and those that failed five times end in another one.
resource "azurerm_role_assignment" "storage" {
  for_each = toset(["Storage Blob Data Owner", "Storage Queue Data Contributor"])

  scope                = var.storage_account_id
  role_definition_name = each.key
  principal_id         = azurerm_function_app_flex_consumption.this.identity[0].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_eventgrid_system_topic" "storage" {
  name                = "${var.name}-storage"
  resource_group_name = var.resource_group_name
  location            = var.location
  source_resource_id  = var.storage_account_id
  topic_type          = "Microsoft.Storage.StorageAccounts"
  tags                = var.tags
}

# The key exists only after the host has started with the deployed function. By name, not through the resource: a
# pending change of the app would otherwise put off reading the key and renew the subscription on every apply.
data "azurerm_function_app_host_keys" "this" {
  count = var.deployed ? 1 : 0

  name                = var.name
  resource_group_name = var.resource_group_name
}

resource "azurerm_eventgrid_system_topic_event_subscription" "new_photo" {
  count = var.deployed ? 1 : 0

  name                = "new-photo"
  resource_group_name = var.resource_group_name
  system_topic        = azurerm_eventgrid_system_topic.storage.name

  included_event_types = ["Microsoft.Storage.BlobCreated"]

  # Only originals. Without this the function's own output would start it again.
  subject_filter {
    subject_begins_with = "/blobServices/default/containers/${var.originals_container}/blobs/"
  }

  webhook_endpoint {
    url = join("", [
      "https://${azurerm_function_app_flex_consumption.this.default_hostname}/runtime/webhooks/blobs",
      "?functionName=Host.Functions.createThumbnails",
      "&code=${data.azurerm_function_app_host_keys.this[0].blobs_extension_key}",
    ])
    # The defaults, written out so that a later plan shows no change.
    max_events_per_batch              = 1
    preferred_batch_size_in_kilobytes = 64
  }

  lifecycle {
    precondition {
      condition     = data.azurerm_function_app_host_keys.this[0].blobs_extension_key != ""
      error_message = "The function app has no key for blob events yet. Deploy the code of thumbnail-function first."
    }
  }

  depends_on = [azurerm_role_assignment.storage, azapi_resource_action.app_settings]
}
