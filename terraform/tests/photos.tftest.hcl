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
      default_hostname = "rso-thumbnails-abc123.azurewebsites.net"
      identity         = { principal_id = "11111111-1111-1111-1111-111111111111" }
    }
  }
}

run "before_the_code_is_deployed" {
  assert {
    condition     = length(module.thumbnail_function.subscriptions) == 0
    error_message = "Event Grid must not subscribe a function that is not there yet."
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
}

run "refuses_a_region_without_the_image_check" {
  command = plan

  variables {
    location = "belgiumcentral"
  }

  expect_failures = [var.location]
}
