variable "name" {
  description = "Globally unique name of the function app; other resources take it as a prefix."
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "storage_account_id" {
  type = string
}

variable "storage_account_name" {
  type = string
}

variable "blob_endpoint" {
  type = string
}

variable "queue_endpoint" {
  type = string
}

variable "package_container_url" {
  type = string
}

variable "originals_container" {
  type = string
}

variable "max_instances" {
  type = number
}

variable "deployed" {
  description = "Whether the function's code is there already; only then can Event Grid subscribe it."
  type        = bool
}

variable "tags" {
  type = map(string)
}
