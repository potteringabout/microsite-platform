# Offline plan tests: the AWS provider is mocked and the platform's SSM
# parameters are faked, so these run with no AWS credentials.
#   terraform init -backend=false && terraform test

mock_provider "aws" {
  override_data {
    target = data.aws_region.current
    values = { region = "eu-west-2" }
  }

  override_data {
    target = data.aws_ssm_parameter.env
    values = {
      insecure_value = <<-JSON
        {
          "log_retention_days": 30,
          "alarm_topic_arn": "arn:aws:sns:eu-west-2:111111111111:alarms",
          "cognito_user_pool_arn": "arn:aws:cognito-idp:eu-west-2:111111111111:userpool/eu-west-2_abc",
          "cognito_domain": "login.dev.apps.example.com",
          "public": {
            "zone_name": "dev.apps.example.com",
            "zone_id": "Z111PUBLIC",
            "certificate_arn": "arn:aws:acm:us-east-1:111111111111:certificate/pub",
            "waf_acl_arn": "arn:aws:wafv2:us-east-1:111111111111:global/webacl/sites/abc"
          },
          "internal": {
            "zone_name": "dev.apps.example.internal",
            "zone_id": "Z111PRIVATE",
            "certificate_arn": "arn:aws:acm:eu-west-2:111111111111:certificate/int",
            "alb_listener_arn": "arn:aws:elasticloadbalancing:eu-west-2:111111111111:listener/app/sites/abc/def",
            "alb_dns_name": "internal-sites-123.eu-west-2.elb.amazonaws.com",
            "alb_zone_id": "ZHURV8PSTC4K8",
            "s3_vpce_id": "vpce-0s3",
            "execute_api_vpce_id": "vpce-0api"
          }
        }
      JSON
    }
  }

  override_data {
    target = data.aws_ssm_parameter.vpc
    values = { insecure_value = "{\"vpc_id\": \"vpc-0shared\", \"subnet_ids\": [\"subnet-a\", \"subnet-b\"]}" }
  }

  override_data {
    target = data.aws_ssm_parameter.egress
    values = { insecure_value = "{\"client_security_group_id\": \"sg-0rdsclient\", \"iam_statements\": [{\"actions\": [\"rds-db:connect\"], \"resources\": [\"*\"]}]}" }
  }

  override_data {
    target = data.aws_ssm_parameter.oidc
    values = { value = "{\"issuer\": \"https://idp.example.com\", \"authorization_endpoint\": \"https://idp.example.com/authorize\", \"token_endpoint\": \"https://idp.example.com/token\", \"user_info_endpoint\": \"https://idp.example.com/userinfo\", \"client_id\": \"abc\", \"client_secret\": \"shh\"}" }
  }

  override_data {
    target = data.aws_vpc.this
    values = { cidr_block = "10.0.0.0/16" }
  }

  override_data {
    target = data.aws_vpc_endpoint.internal
    values = { vpc_id = "vpc-0shared", network_interface_ids = ["eni-1", "eni-2"] }
  }

  override_data {
    target = data.aws_network_interface.internal
    values = { private_ip = "10.0.1.10" }
  }
}

run "public_site" {
  command = plan

  variables {
    site_root   = "./tests/fixtures/public"
    environment = "dev"
    instance    = "pr-7"
    api_package = "./tests/fixtures/api.zip"
  }

  assert {
    condition     = output.url == "https://fixture-public-pr-7.dev.apps.example.com"
    error_message = "Preview hostname should be <name>-<instance>.<public zone>."
  }

  assert {
    condition     = length(module.cloudfront) == 1 && length(aws_lb_listener_rule.web) == 0
    error_message = "Public sites get CloudFront and no ALB rules."
  }

  assert {
    condition     = module.api[0].stage_name == "live"
    error_message = "API stage should be live."
  }

  assert {
    condition     = local.auth == "cognito"
    error_message = "The deprecated api.auth: cognito should still mean auth: cognito."
  }

  assert {
    condition     = keys(local.cognito_scheme) == ["cognito"] && local.op_security.security[0].cognito == ["openid"]
    error_message = "auth: cognito should add the Cognito authoriser, requiring the openid scope, to the spec."
  }

  assert {
    condition     = local.cognito_scheme.cognito.name == "Authorization"
    error_message = "On public sites the browser sends the token in the Authorization header."
  }

  assert {
    condition     = aws_cognito_user_pool_client.site[0].generate_secret == false && contains(aws_cognito_user_pool_client.site[0].callback_urls, "https://fixture-public-pr-7.dev.apps.example.com/")
    error_message = "Public sites get a public app client (no secret) calling back to the site root."
  }

  assert {
    condition     = output.frontend_config.auth == "cognito" && output.frontend_config.cognito.domain == "login.dev.apps.example.com"
    error_message = "The frontend config should tell a public site's browser where to sign in."
  }

  assert {
    condition     = keys(local.api_paths["/claims/{id}"]) == ["get", "parameters"]
    error_message = "Path-level keys such as parameters must survive integration injection."
  }

  assert {
    condition     = keys(module.function) == ["get-claim", "list-claims"]
    error_message = "One Lambda per manifest function."
  }

  assert {
    condition     = length(aws_api_gateway_usage_plan_key.cloudfront) == 1 && local.origin_key_scheme.cloudfront.name == "x-api-key" && local.op_security.security[0].cloudfront == []
    error_message = "Public APIs should require the API key that only CloudFront sends."
  }
}

run "public_site_prod_uses_manifest_domain" {
  command = plan

  variables {
    site_root   = "./tests/fixtures/public"
    environment = "prod"
    api_package = "./tests/fixtures/api.zip"
  }

  assert {
    condition     = output.url == "https://fixture.example.com"
    error_message = "Prod should use the manifest domain."
  }
}

run "internal_site" {
  command = plan

  variables {
    site_root   = "./tests/fixtures/internal"
    environment = "dev"
    api_package = "./tests/fixtures/api.zip"
  }

  assert {
    condition     = output.url == "https://fixture-internal.dev.apps.example.internal"
    error_message = "Internal hostname should sit in the internal zone."
  }

  assert {
    condition     = length(aws_api_gateway_api_key.cloudfront) == 0 && length(local.op_security) == 0
    error_message = "Private APIs need no CloudFront key, and corporate sign-in adds no authoriser."
  }

  assert {
    condition     = length(module.cloudfront) == 0 && length(aws_lb_listener_rule.web) == 1
    error_message = "Internal sites get ALB rules and no CloudFront."
  }

  assert {
    condition     = length(aws_lb_target_group_attachment.internal) == 4
    error_message = "Each VPC endpoint ENI should be a target."
  }

  assert {
    condition     = aws_api_gateway_base_path_mapping.internal[0].base_path == "api"
    error_message = "Private API should be mapped under /api on the site's hostname."
  }

  assert {
    condition     = local.auth == "corporate" && aws_lb_listener_rule.web[0].action[0].type == "authenticate-oidc"
    error_message = "Internal sites default to corporate sign-in at the ALB."
  }

  assert {
    condition     = length(aws_cognito_user_pool_client.site) == 0 && length(local.cognito_scheme) == 0
    error_message = "Corporate sign-in needs no Cognito client or API authoriser."
  }
}

run "internal_cognito_site" {
  command = plan

  variables {
    site_root   = "./tests/fixtures/internal-cognito"
    environment = "dev"
    api_package = "./tests/fixtures/api.zip"
  }

  assert {
    condition     = aws_lb_listener_rule.web[0].action[0].type == "authenticate-cognito" && aws_lb_listener_rule.api[0].action[0].type == "authenticate-cognito"
    error_message = "auth: cognito on an internal site should sign in with Cognito at the ALB."
  }

  assert {
    condition     = aws_lb_listener_rule.api[0].action[0].authenticate_cognito[0].on_unauthenticated_request == "deny" && aws_lb_listener_rule.web[0].action[0].authenticate_cognito[0].on_unauthenticated_request == "authenticate"
    error_message = "API calls should get a 401; page loads should be sent to sign in."
  }

  assert {
    condition     = length(data.aws_ssm_parameter.oidc) == 0
    error_message = "Cognito sites should not read the corporate OIDC settings."
  }

  assert {
    condition     = aws_cognito_user_pool_client.site[0].generate_secret == true && aws_cognito_user_pool_client.site[0].user_pool_id == "eu-west-2_abc"
    error_message = "Internal sites get a confidential client, for the ALB, in the shared pool."
  }

  assert {
    condition     = contains(aws_cognito_user_pool_client.site[0].callback_urls, "https://fixture-int-cognito.dev.apps.example.internal/oauth2/idpresponse")
    error_message = "The ALB's callback is /oauth2/idpresponse on the site's hostname."
  }

  assert {
    condition     = local.cognito_scheme.cognito.name == "x-amzn-oidc-accesstoken" && local.op_security.security[0].cognito == ["openid"]
    error_message = "Behind the ALB, the authoriser should check the access token the ALB forwards."
  }

  assert {
    condition     = output.frontend_config.cognito == null
    error_message = "The ALB signs internal users in, so the browser needs no Cognito settings."
  }
}

run "static_public_site_with_cognito_is_rejected" {
  command = plan

  variables {
    site_root   = "./tests/fixtures/static-public-cognito"
    environment = "dev"
  }

  expect_failures = [terraform_data.manifest_checks]
}

run "static_public_site" {
  command = plan

  variables {
    site_root   = "./tests/fixtures/static-public"
    environment = "dev"
  }

  assert {
    condition     = length(module.api) == 0 && length(module.function) == 0 && length(aws_security_group.functions) == 0
    error_message = "Static sites get no API, functions or function security group."
  }

  assert {
    condition     = length(module.cloudfront) == 1 && length(aws_cloudfront_function.api_prefix) == 0
    error_message = "Static public sites get CloudFront without the /api origin."
  }

  assert {
    condition     = output.url == "https://fixture-static.dev.apps.example.com" && output.api_id == null
    error_message = "Static public site should have a URL and no API id."
  }
}

run "static_internal_site" {
  command = plan

  variables {
    site_root   = "./tests/fixtures/static-internal"
    environment = "dev"
  }

  assert {
    condition     = length(module.api) == 0 && length(aws_api_gateway_domain_name.internal) == 0
    error_message = "Static internal sites get no private API or API domain."
  }

  assert {
    condition     = length(aws_lb_listener_rule.api) == 0 && length(aws_lb_listener_rule.web) == 1 && length(aws_lb_listener_rule.root) == 1
    error_message = "Static internal sites get the root and web ALB rules only."
  }

  assert {
    condition     = keys(aws_lb_target_group.internal) == ["s3"] && length(aws_lb_target_group_attachment.internal) == 2
    error_message = "Static internal sites only target the S3 endpoint."
  }
}

run "operation_without_function_is_rejected" {
  command = plan

  variables {
    site_root   = "./tests/fixtures/mismatch"
    environment = "dev"
    api_package = "./tests/fixtures/api.zip"
  }

  expect_failures = [terraform_data.manifest_checks]
}
