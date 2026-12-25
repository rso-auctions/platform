# Azure resources around photos of items. The cluster (rso-cluster) was made by hand before this and is not here.

resource "azurerm_resource_group" "photos" {
  name     = var.resource_group_name
  location = var.location
  tags     = var.tags
}

# Names of storage accounts, function apps and Content Safety are unique in all of Azure.
resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

module "storage" {
  source = "./modules/storage"

  name                = "rsoauctions${random_string.suffix.result}"
  resource_group_name = azurerm_resource_group.photos.name
  location            = azurerm_resource_group.photos.location
  tags                = var.tags
}

module "thumbnail_function" {
  source = "./modules/thumbnail-function"

  name                  = "rso-thumbnails-${random_string.suffix.result}"
  resource_group_name   = azurerm_resource_group.photos.name
  location              = azurerm_resource_group.photos.location
  storage_account_id    = module.storage.account_id
  storage_account_name  = module.storage.account_name
  blob_endpoint         = module.storage.blob_endpoint
  queue_endpoint        = module.storage.queue_endpoint
  package_container_url = module.storage.package_container_url
  originals_container   = module.storage.originals_container
  max_instances         = var.thumbnail_max_instances
  deployed              = var.thumbnail_function_deployed
  tags                  = var.tags
}

module "content_safety" {
  source = "./modules/content-safety"

  name                = "rso-content-safety-${random_string.suffix.result}"
  resource_group_name = azurerm_resource_group.photos.name
  location            = azurerm_resource_group.photos.location
  sku                 = var.content_safety_sku
  tags                = var.tags
}
