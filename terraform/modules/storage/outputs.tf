output "account_id" {
  value = azurerm_storage_account.this.id
}

output "account_name" {
  value = azurerm_storage_account.this.name
}

output "blob_endpoint" {
  value = azurerm_storage_account.this.primary_blob_endpoint
}

output "queue_endpoint" {
  value = azurerm_storage_account.this.primary_queue_endpoint
}

output "originals_container" {
  value = azurerm_storage_container.this["photos"].name
}

output "package_container_url" {
  description = "Where the function app keeps its deployed code."
  value       = "${azurerm_storage_account.this.primary_blob_endpoint}${azurerm_storage_container.this["function-packages"].name}"
}

output "connection_string" {
  value     = azurerm_storage_account.this.primary_connection_string
  sensitive = true
}

output "allows_public_containers" {
  value = azurerm_storage_account.this.allow_nested_items_to_be_public
}
