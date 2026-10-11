# Platform-owned. Teams change microsite.yaml, not this file.
#
# The pipeline supplies the backend settings and variables, e.g.
#   terraform init -backend-config="bucket=..." -backend-config="key=microsites/claims-tracker/dev/main.tfstate"
#   terraform plan -var environment=dev -var instance=pr-42 -var site_root=$GITHUB_WORKSPACE

terraform {
  required_version = ">= 1.9"

  backend "s3" {
    use_lockfile = true
  }
}

provider "aws" {
  # Region comes from AWS_REGION in the pipeline.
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
