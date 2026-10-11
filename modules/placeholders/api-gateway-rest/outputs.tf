output "id" { value = aws_api_gateway_rest_api.this.id }
output "execution_arn" { value = aws_api_gateway_rest_api.this.execution_arn }
output "stage_name" { value = aws_api_gateway_stage.this.stage_name }
output "invoke_url" { value = aws_api_gateway_stage.this.invoke_url }

output "regional_domain_name" {
  description = "Host name CloudFront uses as the API origin."
  value       = "${aws_api_gateway_rest_api.this.id}.execute-api.${data.aws_region.current.region}.amazonaws.com"
}
