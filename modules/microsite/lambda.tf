# Lambdas run in the shared VPC's private subnets with no internet route.
# They can reach the VPC's interface endpoints and the S3/DynamoDB gateway
# endpoints. Anything else comes from a named egress target, which hands the
# function a platform-owned "client" security group and the IAM it needs.
# Static sites have no functions, so none of this is created for them.

data "aws_vpc" "this" {
  count = local.has_api ? 1 : 0
  id    = local.vpc.vpc_id
}

data "aws_ec2_managed_prefix_list" "gateway" {
  for_each = local.has_api ? toset(["s3", "dynamodb"]) : toset([])
  name     = "com.amazonaws.${data.aws_region.current.region}.${each.key}"
}

resource "aws_security_group" "functions" {
  count       = local.has_api ? 1 : 0
  name_prefix = "${local.site_id}-fn-"
  description = "Lambda functions for ${local.site_id}"
  vpc_id      = local.vpc.vpc_id
  tags        = merge(local.tags, { Name = "${local.site_id}-functions" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "endpoints" {
  count             = local.has_api ? 1 : 0
  security_group_id = aws_security_group.functions[0].id
  description       = "HTTPS to VPC interface endpoints"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = data.aws_vpc.this[0].cidr_block
}

# These had no count before static sites were supported (v1.0.0).
moved {
  from = aws_security_group.functions
  to   = aws_security_group.functions[0]
}

moved {
  from = aws_vpc_security_group_egress_rule.endpoints
  to   = aws_vpc_security_group_egress_rule.endpoints[0]
}

resource "aws_vpc_security_group_egress_rule" "gateway_endpoints" {
  for_each = data.aws_ec2_managed_prefix_list.gateway

  security_group_id = aws_security_group.functions[0].id
  description       = "HTTPS to the ${each.key} gateway endpoint"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = each.value.id
}

module "function" {
  # PLACEHOLDER: swap for the in-house Lambda module, e.g.
  # source = "git::https://github.com/potteringabout/terraform-modules.git//lambda?ref=vX.Y.Z"
  source   = "../placeholders/lambda-function"
  for_each = local.functions

  function_name = "${local.site_id}-${each.key}"
  handler       = each.value.handler
  runtime       = "nodejs22.x"
  memory_size   = each.value.memory
  timeout       = each.value.timeout
  package_path  = local.api_package

  subnet_ids = local.vpc.subnet_ids
  security_group_ids = concat(
    [aws_security_group.functions[0].id],
    [for t in each.value.egress : local.egress[t].client_security_group_id],
  )

  environment = merge(each.value.environment, {
    SITE_NAME   = local.name
    ENVIRONMENT = var.environment
  })

  policy_statements = flatten([for t in each.value.egress : try(local.egress[t].iam_statements, [])])

  log_retention_days = try(local.env.log_retention_days, 30)
  tags               = local.tags
}

resource "aws_lambda_permission" "api" {
  for_each = local.functions

  statement_id  = "AllowApiGateway"
  action        = "lambda:InvokeFunction"
  function_name = module.function[each.key].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${module.api[0].execution_arn}/*/*"
}

resource "aws_cloudwatch_metric_alarm" "errors" {
  for_each = local.functions

  alarm_name          = "${local.site_id}-${each.key}-errors"
  alarm_description   = "Errors in ${module.function[each.key].function_name}"
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  dimensions          = { FunctionName = module.function[each.key].function_name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = compact([try(local.env.alarm_topic_arn, "")])
  tags                = local.tags
}
