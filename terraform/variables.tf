variable "location" {
  description = "Azure region. The subscription allows only these five, and Content Safety checks images in three of them."
  type        = string
  default     = "francecentral"

  validation {
    condition     = contains(["francecentral", "polandcentral", "switzerlandnorth"], var.location)
    error_message = "Use francecentral, polandcentral or switzerlandnorth."
  }
}

variable "resource_group_name" {
  description = "Own resource group, so that destroying it cannot touch the cluster."
  type        = string
  default     = "rso-photos-rg"
}

variable "thumbnail_max_instances" {
  description = "How many instances of the thumbnail function may run at once; the ceiling for speed and for cost."
  type        = number
  default     = 5
}

variable "thumbnail_function_deployed" {
  description = "Set to true once the function's code is deployed: Event Grid checks the endpoint when subscribing."
  type        = bool
  default     = false
}

variable "content_safety_sku" {
  description = "F0 is free (one per subscription), S0 is paid per image."
  type        = string
  default     = "F0"
}

variable "tags" {
  type = map(string)
  default = {
    project    = "rso-auctions"
    managed_by = "terraform"
  }
}
