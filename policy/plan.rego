# Conftest policy run against `terraform show -json` of every plan.
# These are the backstops that make it safe for teams (and their AI tools)
# to change sites without platform review of every PR.
#
#   conftest test --policy platform/policy plan.json

package main

import rego.v1

changes contains rc if {
	some rc in input.resource_changes
	some action in rc.change.actions
	action in {"create", "update"}
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_lambda_function"
	count(object.get(rc.change.after, "vpc_config", [])) == 0
	msg := sprintf("%s: Lambda functions must run in the shared VPC", [rc.address])
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_vpc_security_group_egress_rule"
	rc.change.after.cidr_ipv4 == "0.0.0.0/0"
	msg := sprintf("%s: open internet egress must come from a platform egress target, not the site", [rc.address])
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_s3_bucket_public_access_block"
	some setting in ["block_public_acls", "block_public_policy", "ignore_public_acls", "restrict_public_buckets"]
	rc.change.after[setting] == false
	msg := sprintf("%s: %s must stay true", [rc.address, setting])
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_api_gateway_rest_api"
	not rc.change.after.tags.Exposure
	msg := sprintf("%s: resources must be created through the microsite module", [rc.address])
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_api_gateway_rest_api"
	rc.change.after.tags.Exposure == "internal"
	some t in rc.change.after.endpoint_configuration[0].types
	t != "PRIVATE"
	msg := sprintf("%s: internal sites must use a PRIVATE API", [rc.address])
}

warn contains msg if {
	some rc in input.resource_changes
	"delete" in rc.change.actions
	rc.type in {"aws_s3_bucket", "aws_route53_record"}
	msg := sprintf("%s will be deleted", [rc.address])
}
