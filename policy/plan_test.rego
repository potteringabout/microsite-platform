package main

import rego.v1

lambda(vpc) := {"address": "module.site.module.function[\"x\"].aws_lambda_function.this", "type": "aws_lambda_function", "change": {"actions": ["create"], "after": {"vpc_config": vpc}}}

test_lambda_in_vpc_allowed if {
	count(deny) == 0 with input as {"resource_changes": [lambda([{"subnet_ids": ["subnet-a"]}])]}
}

test_lambda_outside_vpc_denied if {
	count(deny) == 1 with input as {"resource_changes": [lambda([])]}
}

test_open_egress_denied if {
	count(deny) == 1 with input as {"resource_changes": [{"address": "r", "type": "aws_vpc_security_group_egress_rule", "change": {"actions": ["create"], "after": {"cidr_ipv4": "0.0.0.0/0"}}}]}
}

test_public_bucket_denied if {
	count(deny) == 1 with input as {"resource_changes": [{"address": "r", "type": "aws_s3_bucket_public_access_block", "change": {"actions": ["update"], "after": {"block_public_acls": true, "block_public_policy": false, "ignore_public_acls": true, "restrict_public_buckets": true}}}]}
}

test_internal_site_regional_api_denied if {
	count(deny) == 1 with input as {"resource_changes": [{"address": "r", "type": "aws_api_gateway_rest_api", "change": {"actions": ["create"], "after": {"tags": {"Exposure": "internal"}, "endpoint_configuration": [{"types": ["REGIONAL"]}]}}}]}
}

test_internal_site_private_api_allowed if {
	count(deny) == 0 with input as {"resource_changes": [{"address": "r", "type": "aws_api_gateway_rest_api", "change": {"actions": ["create"], "after": {"tags": {"Exposure": "internal"}, "endpoint_configuration": [{"types": ["PRIVATE"]}]}}}]}
}

test_deletes_ignored_by_deny if {
	count(deny) == 0 with input as {"resource_changes": [{"address": "r", "type": "aws_lambda_function", "change": {"actions": ["delete"], "after": null}}]}
}
