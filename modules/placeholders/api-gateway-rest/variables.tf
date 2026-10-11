variable "name" { type = string }

variable "body" {
  description = "OpenAPI document (JSON) with x-amazon-apigateway-integration already added."
  type        = string
}

variable "endpoint_type" {
  type = string
  validation {
    condition     = contains(["REGIONAL", "PRIVATE"], var.endpoint_type)
    error_message = "endpoint_type must be REGIONAL or PRIVATE."
  }
}

variable "vpc_endpoint_ids" {
  type    = list(string)
  default = []
}

variable "policy" {
  description = "Resource policy JSON. Required for PRIVATE APIs."
  type        = string
  default     = null
}

variable "stage_name" {
  type    = string
  default = "live"
}

variable "log_retention_days" {
  type    = number
  default = 30
}

variable "tags" {
  type    = map(string)
  default = {}
}
