variable "name" {
  description = "Globally unique, also the first part of the address."
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "sku" {
  type = string
}

variable "tags" {
  type = map(string)
}
