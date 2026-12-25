output "name" {
  value = azurerm_function_app_flex_consumption.this.name
}

output "subscriptions" {
  description = "The event subscription, or none before the code is deployed."
  value       = azurerm_eventgrid_system_topic_event_subscription.new_photo
  sensitive   = true
}
