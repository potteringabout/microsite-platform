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
