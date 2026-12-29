variable "name" { type = string }
variable "aliases" { type = list(string) }

variable "acm_certificate_arn" {
  description = "Certificate in us-east-1 covering the aliases."
  type        = string
}

variable "web_acl_id" {
  description = "WAFv2 web ACL ARN (CLOUDFRONT scope)."
  type        = string
}

variable "s3_bucket_regional_domain_name" { type = string }
variable "spa_function_arn" { type = string }
# Leave the api_* inputs null for a site with no API.
variable "api_domain_name" {
  type    = string
  default = null
}

variable "api_origin_path" {
  type    = string
  default = null
}

variable "api_function_arn" {
  type    = string
  default = null
}

variable "api_origin_key" {
  description = "API key sent to the API origin as x-api-key. Required with api_domain_name."
  type        = string
  default     = null
  sensitive   = true
}

variable "price_class" {
  type    = string
  default = "PriceClass_100"
}

variable "tags" {
  type    = map(string)
  default = {}
}
