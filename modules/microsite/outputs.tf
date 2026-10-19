output "url" {
  description = "Site URL."
  value       = "https://${local.host}"
}

output "exposure" {
  value = local.exposure
}

output "web_bucket" {
  description = "Bucket the pipeline syncs the built frontend into."
  value       = local.public ? module.public_bucket[0].bucket_id : module.internal_bucket[0].bucket_id
}

output "cloudfront_distribution_id" {
  description = "Distribution to invalidate after a deploy (public sites only)."
  value       = local.public ? module.cloudfront[0].distribution_id : null
}

output "api_id" {
  description = "REST API id, or null for a static site."
  value       = one(module.api[*].id)
}

output "function_names" {
  value = { for k, f in module.function : k => f.function_name }
}

output "auth" {
  description = "Who can use the site: corporate, cognito or none."
  value       = local.auth
}

output "frontend_config" {
  description = "Published as /site-config.json so the frontend knows how users sign in. cognito is set only where the browser signs in itself (public sites with auth: cognito)."
  value = {
    exposure = local.exposure
    auth     = local.auth
    cognito  = local.public && local.use_cognito ? {
      domain    = local.cognito_domain
      client_id = one(aws_cognito_user_pool_client.site[*].id)
      scopes    = local.cognito_scopes
    } : null
  }
}
