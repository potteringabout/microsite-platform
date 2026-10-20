# Platform-owned. Teams change microsite.yaml, not this file.
#
# The pipeline's OIDC credentials are for the identity account, which holds
# the state bucket. The backend uses them as-is; the provider then assumes
# target_role_name in target_account_id to manage the site's resources.
#
# The pipeline supplies the backend settings and variables, e.g.
#   terraform init -backend-config="bucket=..." -backend-config="key=potteringabout/claims-tracker/dev/terraform.tfstate"
#   terraform plan -var environment=dev -var instance=pr-42 -var site_root=$GITHUB_WORKSPACE \
#     -var target_account_id=123456789012

terraform {
  required_version = ">= 1.9"

  backend "s3" {
    use_lockfile = true
  }
}

provider "aws" {
  # Region comes from AWS_REGION in the pipeline.
  assume_role {
    role_arn     = "arn:aws:iam::${var.target_account_id}:role/${var.target_role_name}"
    session_name = "microsite-terraform"
  }
}

variable "target_account_id" {
  type        = string
  description = "AWS account the site deploys into."

  validation {
    condition     = can(regex("^[0-9]{12}$", var.target_account_id))
    error_message = "target_account_id must be a 12-digit AWS account ID."
  }
}

variable "target_role_name" {
  type        = string
  default     = "microsite-deploy"
  description = "Role in the target account that the identity-account role can assume."
}

variable "environment" {
  type = string
}

variable "instance" {
  type    = string
  default = ""
}

variable "site_root" {
  type        = string
  description = "Checkout of the site repo (the folder holding microsite.yaml)."
}

module "site" {
  source      = "./modules/microsite"
  site_root   = var.site_root
  environment = var.environment
  instance    = var.instance
}

output "url" { value = module.site.url }
output "exposure" { value = module.site.exposure }
output "web_bucket" { value = module.site.web_bucket }
output "cloudfront_distribution_id" { value = module.site.cloudfront_distribution_id }
output "function_names" { value = module.site.function_names }
output "auth" { value = module.site.auth }
output "frontend_config" { value = module.site.frontend_config }
