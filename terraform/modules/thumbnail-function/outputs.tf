output "name" {
  value = azurerm_function_app_flex_consumption.this.name
}

output "subscriptions" {
  description = "The event subscription, or none before the code is deployed."
  value       = azurerm_eventgrid_system_topic_event_subscription.new_photo
  sensitive   = true
}

output "app_settings" {
  value = azurerm_function_app_flex_consumption.this.app_settings
}

output "storage_roles" {
  description = "What the function may do with the storage account."
  value       = toset([for role in azurerm_role_assignment.storage : role.role_definition_name])
}
