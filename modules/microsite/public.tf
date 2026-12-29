# exposure: public
# CloudFront + WAF in front of an S3 origin (OAC) and the regional API.
# /api/* goes to API Gateway on the same hostname, so there is no CORS.
# CloudFront adds the API key the public API requires (api.tf), so callers
# cannot skip the WAF by using the execute-api URL directly.
# Static sites get the S3 origin only.

module "public_bucket" {
  # PLACEHOLDER: swap for the in-house S3 module.
  source = "../placeholders/s3-bucket"
  count  = local.public ? 1 : 0

  bucket_name = "${local.site_id}-web-${data.aws_caller_identity.current.account_id}"
  tags        = local.tags
}

resource "aws_cloudfront_function" "spa_rewrite" {
  count   = local.public ? 1 : 0
  name    = "${local.site_id}-spa"
  runtime = "cloudfront-js-2.0"
  comment = "Serve index.html for client-side routes"
  code    = <<-JS
    function handler(event) {
      var request = event.request;
      if (request.uri.indexOf('.') === -1) {
        request.uri = '/index.html';
      }
      return request;
    }
  JS
}

resource "aws_cloudfront_function" "api_prefix" {
  count   = local.public && local.has_api ? 1 : 0
  name    = "${local.site_id}-api"
  runtime = "cloudfront-js-2.0"
  comment = "Strip /api before forwarding to API Gateway"
  code    = <<-JS
    function handler(event) {
      var request = event.request;
      request.uri = request.uri.replace(/^\/api/, '') || '/';
      return request;
    }
  JS
}

module "cloudfront" {
  # PLACEHOLDER: swap for the in-house CloudFront module and map these inputs
  # onto its interface.
  # source = "git::https://github.com/potteringabout/terraform-modules.git//cloudfront?ref=vX.Y.Z"
  source = "../placeholders/cloudfront-site"
  count  = local.public ? 1 : 0

  name                = local.site_id
  aliases             = [local.host]
  acm_certificate_arn = local.env.public.certificate_arn
  web_acl_id          = local.env.public.waf_acl_arn

  s3_bucket_regional_domain_name = module.public_bucket[0].bucket_regional_domain_name
  spa_function_arn               = aws_cloudfront_function.spa_rewrite[0].arn

  api_domain_name  = local.has_api ? module.api[0].regional_domain_name : null
  api_origin_path  = local.has_api ? "/${module.api[0].stage_name}" : null
  api_function_arn = local.has_api ? aws_cloudfront_function.api_prefix[0].arn : null
  api_origin_key   = local.has_api ? aws_api_gateway_api_key.cloudfront[0].value : null

  tags = local.tags
}

resource "aws_s3_bucket_policy" "public" {
  count  = local.public ? 1 : 0
  bucket = module.public_bucket[0].bucket_id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "CloudFrontRead"
      Effect    = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action    = "s3:GetObject"
      Resource  = "${module.public_bucket[0].bucket_arn}/*"
      Condition = { StringEquals = { "AWS:SourceArn" = module.cloudfront[0].distribution_arn } }
    }]
  })
}

resource "aws_route53_record" "public" {
  count   = local.public ? 1 : 0
  zone_id = local.env.public.zone_id
  name    = local.host
  type    = "A"

  alias {
    name                   = module.cloudfront[0].domain_name
    zone_id                = module.cloudfront[0].hosted_zone_id
    evaluate_target_health = false
  }
}
