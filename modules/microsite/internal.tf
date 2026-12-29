# exposure: internal
# A host-based rule on the platform's shared internal ALB. Users sign in at
# the ALB: with the corporate IdP (auth: corporate, authenticate-oidc) or with
# the platform's Cognito user pool (auth: cognito, authenticate-cognito). The
# ALB forwards:
#   /api/*  -> the platform's execute-api VPC endpoint, matched to this site's
#              private API by a private custom domain with base path "api"
#   /*      -> the platform's S3 interface endpoint; the bucket is named after
#              the hostname so S3 resolves it from the Host header
# Static sites get only the S3 path: no private API, domain or /api/* rule.
#
# Known gap (see README): the ALB cannot rewrite deep links to /index.html, so
# internal frontends use hash-based routes for now.

module "internal_bucket" {
  # PLACEHOLDER: swap for the in-house S3 module.
  source = "../placeholders/s3-bucket"
  count  = local.internal ? 1 : 0

  bucket_name = local.host
  tags        = local.tags
}

resource "aws_s3_bucket_policy" "internal" {
  count  = local.internal ? 1 : 0
  bucket = module.internal_bucket[0].bucket_id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "ReadThroughVpcEndpoint"
      Effect    = "Allow"
      Principal = "*"
      Action    = "s3:GetObject"
      Resource  = "${module.internal_bucket[0].bucket_arn}/*"
      Condition = { StringEquals = { "aws:SourceVpce" = local.env.internal.s3_vpce_id } }
    }]
  })
}

# --- Private custom domain so the ALB can reach this site's private API -----

resource "aws_api_gateway_domain_name" "internal" {
  count           = local.internal && local.has_api ? 1 : 0
  domain_name     = local.host
  certificate_arn = local.env.internal.certificate_arn
  security_policy = "TLS_1_2"

  endpoint_configuration {
    types = ["PRIVATE"]
  }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = "*"
      Action    = "execute-api:Invoke"
      Resource  = "execute-api:/*"
      Condition = { StringEquals = { "aws:SourceVpce" = local.env.internal.execute_api_vpce_id } }
    }]
  })

  tags = local.tags
}

resource "aws_api_gateway_domain_name_access_association" "internal" {
  count                          = local.internal && local.has_api ? 1 : 0
  access_association_source      = local.env.internal.execute_api_vpce_id
  access_association_source_type = "VPCE"
  domain_name_arn                = aws_api_gateway_domain_name.internal[0].arn
  tags                           = local.tags
}

resource "aws_api_gateway_base_path_mapping" "internal" {
  count          = local.internal && local.has_api ? 1 : 0
  api_id         = module.api[0].id
  stage_name     = module.api[0].stage_name
  domain_name    = aws_api_gateway_domain_name.internal[0].domain_name
  domain_name_id = aws_api_gateway_domain_name.internal[0].domain_name_id
  base_path      = "api"
}

# --- ALB target groups: the shared VPC endpoints' ENI addresses -------------

data "aws_vpc_endpoint" "internal" {
  for_each = local.internal ? merge(
    { s3 = local.env.internal.s3_vpce_id },
    local.has_api ? { execute_api = local.env.internal.execute_api_vpce_id } : {},
  ) : {}
  id = each.value
}

locals {
  # "s3/eni-123" => { svc = "s3", eni = "eni-123" }
  endpoint_enis = merge([
    for svc, ep in data.aws_vpc_endpoint.internal : {
      for eni in ep.network_interface_ids : "${svc}/${eni}" => { svc = svc, eni = eni }
    }
  ]...)
}

data "aws_network_interface" "internal" {
  for_each = local.endpoint_enis
  id       = each.value.eni
}

resource "aws_lb_target_group" "internal" {
  for_each = data.aws_vpc_endpoint.internal

  # Name left to Terraform: target group names are capped at 32 characters.
  port        = 443
  protocol    = "HTTPS"
  target_type = "ip"
  vpc_id      = each.value.vpc_id

  health_check {
    protocol = "HTTPS"
    path     = "/"
    # Endpoints answer health checks (no Host header) with 4xx; any HTTP
    # response proves the ENI is reachable.
    matcher = "200-499"
  }

  tags = merge(local.tags, { Name = "${local.site_id}-${each.key}" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_lb_target_group_attachment" "internal" {
  for_each = local.endpoint_enis

  target_group_arn = aws_lb_target_group.internal[each.value.svc].arn
  target_id        = data.aws_network_interface.internal[each.key].private_ip
  port             = 443
}

# --- Listener rules on the shared ALB, evaluated in this order --------------
# Priorities are left unset so AWS appends each rule after the current
# highest; depends_on keeps this site's rules in the right relative order on
# create, and replace_triggered_by on the web rule keeps it there later.
#
# The ALB's sign-in is only a gate if the ALB is the only way in: the shared
# S3 and execute-api endpoints must admit only the ALB's security group (see
# "Internal front door" in the README). The bucket and API policies below
# check aws:SourceVpce, which anything that can reach those endpoints passes.

locals {
  oidc = local.use_corp_oidc ? jsondecode(data.aws_ssm_parameter.oidc[0].value) : null
}

data "aws_ssm_parameter" "oidc" {
  count = local.use_corp_oidc ? 1 : 0
  name  = "${var.platform_ssm_prefix}/${var.environment}/oidc"
}

resource "aws_lb_listener_rule" "root" {
  count        = local.internal ? 1 : 0
  listener_arn = local.env.internal.alb_listener_arn

  condition {
    host_header { values = [local.host] }
  }
  condition {
    path_pattern { values = ["/"] }
  }

  action {
    type = "redirect"
    redirect {
      path        = "/index.html"
      status_code = "HTTP_302"
    }
  }

  tags = local.tags
}

resource "aws_lb_listener_rule" "api" {
  count        = local.internal && local.has_api ? 1 : 0
  listener_arn = local.env.internal.alb_listener_arn

  condition {
    host_header { values = [local.host] }
  }
  condition {
    path_pattern { values = ["/api/*"] }
  }

  dynamic "action" {
    for_each = local.use_corp_oidc ? [1] : []
    content {
      type  = "authenticate-oidc"
      order = 1
      authenticate_oidc {
        issuer                     = local.oidc.issuer
        authorization_endpoint     = local.oidc.authorization_endpoint
        token_endpoint             = local.oidc.token_endpoint
        user_info_endpoint         = local.oidc.user_info_endpoint
        client_id                  = local.oidc.client_id
        client_secret              = local.oidc.client_secret
        on_unauthenticated_request = "deny" # API calls get 401, not a login redirect
      }
    }
  }

  dynamic "action" {
    for_each = local.use_cognito ? [1] : []
    content {
      type  = "authenticate-cognito"
      order = 1
      authenticate_cognito {
        user_pool_arn              = local.cognito_user_pool_arn
        user_pool_client_id        = aws_cognito_user_pool_client.site[0].id
        user_pool_domain           = local.cognito_domain
        scope                      = join(" ", local.cognito_scopes)
        on_unauthenticated_request = "deny" # API calls get 401, not a login redirect
      }
    }
  }

  action {
    type             = "forward"
    order            = 2
    target_group_arn = aws_lb_target_group.internal["execute_api"].arn
  }

  tags       = local.tags
  depends_on = [aws_lb_listener_rule.root]
}

resource "aws_lb_listener_rule" "web" {
  count        = local.internal ? 1 : 0
  listener_arn = local.env.internal.alb_listener_arn

  condition {
    host_header { values = [local.host] }
  }

  dynamic "action" {
    for_each = local.use_corp_oidc ? [1] : []
    content {
      type  = "authenticate-oidc"
      order = 1
      authenticate_oidc {
        issuer                     = local.oidc.issuer
        authorization_endpoint     = local.oidc.authorization_endpoint
        token_endpoint             = local.oidc.token_endpoint
        user_info_endpoint         = local.oidc.user_info_endpoint
        client_id                  = local.oidc.client_id
        client_secret              = local.oidc.client_secret
        on_unauthenticated_request = "authenticate"
      }
    }
  }

  dynamic "action" {
    for_each = local.use_cognito ? [1] : []
    content {
      type  = "authenticate-cognito"
      order = 1
      authenticate_cognito {
        user_pool_arn              = local.cognito_user_pool_arn
        user_pool_client_id        = aws_cognito_user_pool_client.site[0].id
        user_pool_domain           = local.cognito_domain
        scope                      = join(" ", local.cognito_scopes)
        on_unauthenticated_request = "authenticate"
      }
    }
  }

  action {
    type             = "forward"
    order            = 2
    target_group_arn = aws_lb_target_group.internal["s3"].arn
  }

  tags       = local.tags
  depends_on = [aws_lb_listener_rule.api]

  # This host-only rule must come after the /api/* rule. Rules without a
  # priority are appended, so when the API rule is added (a static site gains
  # an API) or replaced, this rule is recreated behind it. That costs a few
  # seconds of 404s for this site's pages during that one apply.
  lifecycle {
    replace_triggered_by = [terraform_data.api_rule]
  }
}

# Tracks the API rule's id (null for a static site) so the web rule can be
# replaced when it changes. replace_triggered_by cannot point at the API rule
# itself, because a static site has no instance of it.
resource "terraform_data" "api_rule" {
  count = local.internal ? 1 : 0
  input = one(aws_lb_listener_rule.api[*].id)
}

resource "aws_route53_record" "internal" {
  count   = local.internal ? 1 : 0
  zone_id = local.env.internal.zone_id
  name    = local.host
  type    = "A"

  alias {
    name                   = local.env.internal.alb_dns_name
    zone_id                = local.env.internal.alb_zone_id
    evaluate_target_health = false
  }
}
