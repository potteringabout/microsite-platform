# Composite "microsite" module.
#
# Reads microsite.yaml and the site's OpenAPI spec, looks up shared platform
# settings from SSM, and wires the in-house modules together. Everything a team
# should not have to decide (naming, tagging, network placement, front door,
# logging) is decided here.

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  manifest = yamldecode(file("${var.site_root}/microsite.yaml"))

  name     = local.manifest.name
  exposure = local.manifest.exposure
  public   = local.exposure == "public"
  internal = local.exposure == "internal"

  # claims-tracker-dev, or claims-tracker-dev-pr-42 for a preview.
  site_id = join("-", compact([local.name, var.environment, var.instance]))

  # Static sites leave out api, functions and vpc: no API, no Lambdas.
  has_api     = try(local.manifest.api, null) != null
  api_package = coalesce(var.api_package, "${var.site_root}/build/api.zip")
  spec        = local.has_api ? yamldecode(file("${var.site_root}/${local.manifest.api.spec}")) : null

  # Who can use the site. The top-level `auth` wins; `api.auth: cognito` is
  # the pre-v1.1 spelling and still means cognito. Defaults: corporate
  # sign-in at the ALB for internal sites, open for public ones.
  manifest_auth   = try(local.manifest.auth, null)
  legacy_api_auth = try(local.manifest.api.auth, "none")
  auth            = coalesce(
    local.manifest_auth,
    local.legacy_api_auth == "cognito" ? "cognito" : null,
    local.internal ? "corporate" : "none",
  )
  use_cognito    = local.auth == "cognito"
  use_corp_oidc  = local.internal && local.auth == "corporate"
  api_authoriser = local.use_cognito && local.has_api

  functions = {
    for f in try(local.manifest.functions, []) : f.name => {
      handler     = f.handler
      memory      = try(f.memory, 256)
      timeout     = try(f.timeout, 10)
      egress      = try(f.egress, [])
      environment = try(f.environment, {})
    }
  }

  egress_targets = toset(flatten([for f in local.functions : f.egress]))

  # Hostname: the manifest's domain in prod, otherwise <name>[-<instance>].<environment zone>.
  zone_name    = local.public ? local.env.public.zone_name : local.env.internal.zone_name
  default_host = "${join("-", compact([local.name, var.instance]))}.${local.zone_name}"
  host         = var.environment == "prod" && var.instance == "" && try(local.manifest.domain, null) != null ? local.manifest.domain : local.default_host

  tags = {
    Site        = local.name
    Owner       = local.manifest.owner
    Environment = var.environment
    Instance    = var.instance == "" ? "main" : var.instance
    Exposure    = local.exposure
    ManagedBy   = "microsite-module"
  }
}

# ---------------------------------------------------------------------------
# Platform lookups. The platform team publishes these; sites only read them.
# Contract documented in README.md at the repo root.
# ---------------------------------------------------------------------------

data "aws_ssm_parameter" "env" {
  name = "${var.platform_ssm_prefix}/${var.environment}/config"
}

data "aws_ssm_parameter" "vpc" {
  count = local.has_api ? 1 : 0
  name  = "${var.platform_ssm_prefix}/vpc/${local.manifest.vpc}"
}

data "aws_ssm_parameter" "egress" {
  for_each = local.egress_targets
  name     = "${var.platform_ssm_prefix}/egress/${each.key}"
}

locals {
  # Plain String parameters, so insecure_value keeps plan output readable.
  env    = jsondecode(data.aws_ssm_parameter.env.insecure_value)
  vpc    = one([for p in data.aws_ssm_parameter.vpc : jsondecode(p.insecure_value)])
  egress = { for k, p in data.aws_ssm_parameter.egress : k => jsondecode(p.insecure_value) }
}

# Fail early with a readable message instead of a Terraform lookup error.
resource "terraform_data" "manifest_checks" {
  input = local.site_id

  lifecycle {
    precondition {
      condition     = length(setsubtract(local.operation_ids, keys(local.functions))) == 0
      error_message = "Every operationId in ${try(local.manifest.api.spec, "the API spec")} must match a function name in microsite.yaml. Missing: ${join(", ", setsubtract(local.operation_ids, keys(local.functions)))}"
    }
    precondition {
      condition     = local.internal ? contains(["corporate", "cognito"], local.auth) : contains(["none", "cognito"], local.auth)
      error_message = "auth '${local.auth}' is not allowed for ${local.exposure} sites. Internal: corporate or cognito. Public: none or cognito."
    }
    precondition {
      condition     = local.manifest_auth == null || local.legacy_api_auth == "none" || local.manifest_auth == local.legacy_api_auth
      error_message = "auth and api.auth disagree. api.auth is deprecated: remove it and keep the top-level auth."
    }
    precondition {
      condition     = !(local.internal && local.legacy_api_auth != "none")
      error_message = "Internal sites sign in at the ALB: use the top-level auth (corporate or cognito), not api.auth."
    }
    precondition {
      condition     = !(local.public && local.use_cognito && !local.has_api)
      error_message = "auth: cognito on a public site protects its API, and this site has none. Public static files cannot be put behind Cognito."
    }
    precondition {
      condition     = !local.use_cognito || (local.cognito_user_pool_id != "" && local.cognito_domain != "")
      error_message = "auth is cognito but the platform has not published cognito_user_pool_arn and cognito_domain for ${var.environment}."
    }
  }
}
