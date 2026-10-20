# One REST API per site, built from the team's OpenAPI spec. The module adds
# the Lambda integrations (matched by operationId) and, for auth: cognito, a
# Cognito authoriser on every operation. Teams only ever edit paths and
# schemas in the spec.
#
# The authoriser checks a Cognito *access token* with the openid scope, so
# handlers get the same claims behind both front doors:
#   public   - the frontend signs in (code + PKCE) and sends the token in
#              the Authorization header
#   internal - the ALB signs the user in (authenticate-cognito) and forwards
#              the token in x-amzn-oidc-accesstoken
#
# Paths in the spec have no /api prefix: both front doors strip it.
# Static sites (no api in the manifest) get no API at all.

locals {
  http_methods = ["get", "put", "post", "delete", "patch", "head", "options"]

  operation_ids = toset(flatten([
    for path, item in try(local.spec.paths, {}) : [
      for method, op in item : op.operationId if contains(local.http_methods, method)
    ]
  ]))

  cognito_token_header = local.internal ? "x-amzn-oidc-accesstoken" : "Authorization"

  cognito_scheme = {
    for k, v in {
      cognito = {
        type                           = "apiKey"
        name                           = local.cognito_token_header
        in                             = "header"
        "x-amazon-apigateway-authtype" = "cognito_user_pools"
        "x-amazon-apigateway-authorizer" = {
          type         = "cognito_user_pools"
          providerARNs = [try(local.env.cognito_user_pool_arn, "")]
        }
      }
    } : k => v if local.api_authoriser
  }

  op_security = { for k, v in { security = [{ cognito = ["openid"] }] } : k => v if local.api_authoriser }

  api_paths = {
    for path, item in try(local.spec.paths, {}) : path => merge(item, {
      for method, op in item : method => merge(op, local.op_security, {
        "x-amazon-apigateway-integration" = {
          type       = "aws_proxy"
          httpMethod = "POST"
          uri        = try(module.function[op.operationId].invoke_arn, "missing-function")
        }
      }) if contains(local.http_methods, method)
    })
  }

  api_body = local.has_api ? jsonencode(merge(local.spec, {
    paths = local.api_paths
    components = merge(try(local.spec.components, {}), {
      securitySchemes = merge(try(local.spec.components.securitySchemes, {}), local.cognito_scheme)
    })
  })) : null

  # Private APIs only accept calls through the platform's execute-api endpoint.
  api_policy = local.internal ? jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = "*"
      Action    = "execute-api:Invoke"
      Resource  = "execute-api:/*"
      Condition = { StringEquals = { "aws:SourceVpce" = local.env.internal.execute_api_vpce_id } }
    }]
  }) : null
}

module "api" {
  # PLACEHOLDER: swap for the in-house API Gateway module, e.g.
  # source = "git::https://github.com/potteringabout/terraform-modules.git//api-gateway?ref=vX.Y.Z"
  source = "../placeholders/api-gateway-rest"
  count  = local.has_api ? 1 : 0

  name             = local.site_id
  body             = local.api_body
  endpoint_type    = local.internal ? "PRIVATE" : "REGIONAL"
  vpc_endpoint_ids = local.internal ? [local.env.internal.execute_api_vpce_id] : []
  policy           = local.api_policy
  stage_name       = "live"

  log_retention_days = try(local.env.log_retention_days, 30)
  tags               = local.tags

  depends_on = [terraform_data.manifest_checks]
}

# The API had no count before static sites were supported (v1.0.0).
moved {
  from = module.api
  to   = module.api[0]
}
