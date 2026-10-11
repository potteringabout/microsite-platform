variable "site_root" {
  description = "Path to the site repo root (the folder holding microsite.yaml)."
  type        = string
}

variable "environment" {
  description = "Target environment: dev, test or prod."
  type        = string

  validation {
    condition     = contains(["dev", "test", "prod"], var.environment)
    error_message = "environment must be dev, test or prod."
  }
}

variable "instance" {
  description = "Optional suffix for parallel copies of a site in one environment, e.g. pr-42 for a preview."
  type        = string
  default     = ""

  validation {
    condition     = can(regex("^([a-z0-9-]{1,12})?$", var.instance))
    error_message = "instance must be empty or up to 12 lowercase letters, digits or hyphens."
  }
}

variable "api_package" {
  description = "Path to the Lambda zip built by the pipeline. Defaults to <site_root>/build/api.zip."
  type        = string
  default     = null
}

variable "platform_ssm_prefix" {
  description = "SSM Parameter Store prefix where the platform team publishes shared settings (see platform/README.md)."
  type        = string
  default     = "/microsite-platform"
}
