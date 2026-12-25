variable "name" {
  description = "Globally unique, 3 to 24 lower-case letters and digits."
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "tags" {
  type = map(string)
}
