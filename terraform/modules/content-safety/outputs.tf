output "endpoint" {
  value = azurerm_cognitive_account.this.endpoint
}

output "key" {
  value     = azurerm_cognitive_account.this.primary_access_key
  sensitive = true
}
