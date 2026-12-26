output "name" {
  value = azurerm_function_app_flex_consumption.this.name
}

output "subscriptions" {
  description = "The event subscription, or none before the code is deployed."
  value       = azurerm_eventgrid_system_topic_event_subscription.new_photo
  sensitive   = true
}

output "app_settings" {
  description = "The settings as they are written last."
  value       = azapi_resource_action.app_settings.body.properties
  sensitive   = true
}

output "app_settings_id" {
  value = azapi_resource_action.app_settings.resource_id
}

output "storage_roles" {
  description = "What the function may do with the storage account."
  value       = toset([for role in azurerm_role_assignment.storage : role.role_definition_name])
}
