# Runs without Azure: the provider is a mock, so this checks what would be created, not whether Azure accepts it.

mock_provider "azurerm" {
  mock_resource "azurerm_storage_account" {
    defaults = {
      id                     = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rso-photos-rg/providers/Microsoft.Storage/storageAccounts/rsoauctionsabc123"
      primary_blob_endpoint  = "https://rsoauctionsabc123.blob.core.windows.net/"
      primary_queue_endpoint = "https://rsoauctionsabc123.queue.core.windows.net/"
    }
  }
  mock_resource "azurerm_service_plan" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rso-photos-rg/providers/Microsoft.Web/serverFarms/plan"
    }
  }
  mock_resource "azurerm_log_analytics_workspace" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rso-photos-rg/providers/Microsoft.OperationalInsights/workspaces/logs"
    }
  }
  mock_resource "azurerm_function_app_flex_consumption" {
    defaults = {
      id               = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rso-photos-rg/providers/Microsoft.Web/sites/rso-thumbnails-abc123"
      default_hostname = "rso-thumbnails-abc123.azurewebsites.net"
      identity         = { principal_id = "11111111-1111-1111-1111-111111111111" }
    }
  }
  mock_data "azurerm_function_app_host_keys" {
    defaults = { blobs_extension_key = "test-key" }
  }
}

mock_provider "azapi" {}

run "before_the_code_is_deployed" {
  variables {
    thumbnail_function_deployed = false
  }

  assert {
    condition     = length(module.thumbnail_function.subscriptions) == 0
    error_message = "Event Grid must not subscribe a function that is not there yet."
  }

  assert {
    condition = {
      for name, value in module.thumbnail_function.app_settings : name => value if name != "APPLICATIONINSIGHTS_CONNECTION_STRING"
      } == {
      AzureWebJobsStorage__blobServiceUri  = "https://rsoauctionsabc123.blob.core.windows.net/"
      AzureWebJobsStorage__queueServiceUri = "https://rsoauctionsabc123.queue.core.windows.net/"
      PhotosStorage__blobServiceUri        = "https://rsoauctionsabc123.blob.core.windows.net/"
      PhotosStorage__queueServiceUri       = "https://rsoauctionsabc123.queue.core.windows.net/"
    }
    error_message = "The function must reach storage with its identity, without a connection string."
  }

  assert {
    condition     = endswith(module.thumbnail_function.app_settings_id, "/sites/rso-thumbnails-abc123/config/appsettings")
    error_message = "The settings must replace those of the function app."
  }

  assert {
    condition     = module.thumbnail_function.storage_roles == toset(["Storage Blob Data Owner", "Storage Queue Data Contributor"])
    error_message = "The blob trigger needs exactly these two roles."
  }

  assert {
    condition     = !module.storage.allows_public_containers
    error_message = "Originals hold the place where the photo was taken, so no container may be public."
  }
}

run "after_the_code_is_deployed" {
  variables {
    thumbnail_function_deployed = true
  }

  assert {
    condition     = one(module.thumbnail_function.subscriptions).subject_filter[0].subject_begins_with == "/blobServices/default/containers/photos/blobs/"
    error_message = "Only originals may start the function, or its own output would start it again."
  }

  assert {
    condition     = one(module.thumbnail_function.subscriptions).webhook_endpoint[0].url == "https://rso-thumbnails-abc123.azurewebsites.net/runtime/webhooks/blobs?functionName=Host.Functions.createThumbnails&code=test-key"
    error_message = "Events must go to the function createThumbnails, with the key."
  }
}

run "refuses_a_subscription_without_the_key" {
  command = plan

  module {
    source = "./modules/thumbnail-function"
  }

  variables {
    name                  = "rso-thumbnails-abc123"
    resource_group_name   = "rso-photos-rg"
    location              = "francecentral"
    storage_account_id    = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rso-photos-rg/providers/Microsoft.Storage/storageAccounts/rsoauctionsabc123"
    blob_endpoint         = "https://rsoauctionsabc123.blob.core.windows.net/"
    queue_endpoint        = "https://rsoauctionsabc123.queue.core.windows.net/"
    package_container_url = "https://rsoauctionsabc123.blob.core.windows.net/function-packages"
    originals_container   = "photos"
    max_instances         = 1
    deployed              = true
    tags                  = {}
  }

  override_data {
    target = data.azurerm_function_app_host_keys.this[0]
    values = { blobs_extension_key = "" }
  }

  expect_failures = [azurerm_eventgrid_system_topic_event_subscription.new_photo]
}

run "refuses_a_region_without_the_image_check" {
  command = plan

  variables {
    location = "belgiumcentral"
  }

  expect_failures = [var.location]
}
