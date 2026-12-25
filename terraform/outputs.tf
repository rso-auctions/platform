output "thumbnail_function_name" {
  description = "Where to deploy the code of thumbnail-function."
  value       = module.thumbnail_function.name
}

output "photos_connection_string" {
  description = "For catalog-service (RSO_PHOTOS_CONNECTION_STRING), into a Kubernetes Secret."
  value       = module.storage.connection_string
  sensitive   = true
}

output "content_safety_endpoint" {
  description = "Address of the image check."
  value       = module.content_safety.endpoint
}

output "content_safety_key" {
  description = "Key for the image check, into a Kubernetes Secret."
  value       = module.content_safety.key
  sensitive   = true
}
