# auth: cognito
# Each site instance gets its own app client in the platform's shared user
# pool, so every hostname (prod, dev, each PR preview) has a callback URL of
# its own and goes away with the instance.
#   internal - confidential client: the ALB holds the secret and runs the
#              sign-in (authenticate-cognito in internal.tf)
#   public   - public client: the browser signs in with code + PKCE, using
#              the domain and client id the pipeline publishes in
#              /site-config.json (see frontend_config in outputs.tf)

locals {
  cognito_user_pool_arn = try(local.env.cognito_user_pool_arn, "")
  cognito_user_pool_id  = try(split("/", local.cognito_user_pool_arn)[1], "")
  cognito_domain        = try(local.env.cognito_domain, "")
  cognito_scopes        = ["openid", "email", "profile"]
}

resource "aws_cognito_user_pool_client" "site" {
  count        = local.use_cognito ? 1 : 0
  name         = local.site_id
  user_pool_id = local.cognito_user_pool_id

  generate_secret                      = local.internal
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = local.cognito_scopes
  supported_identity_providers         = try(local.env.cognito_identity_providers, ["COGNITO"])
  callback_urls                        = [local.internal ? "https://${local.host}/oauth2/idpresponse" : "https://${local.host}/"]
  logout_urls                          = ["https://${local.host}/"]

  explicit_auth_flows           = ["ALLOW_REFRESH_TOKEN_AUTH"]
  prevent_user_existence_errors = "ENABLED"
  enable_token_revocation       = true

  access_token_validity  = 60
  id_token_validity      = 60
  refresh_token_validity = 12

  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "hours"
  }

  depends_on = [terraform_data.manifest_checks]
}
