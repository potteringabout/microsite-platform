# Platform pieces

Everything here belongs to the platform team and moves to its own repo
before rollout. Sites pin it by version.

| Path | What |
|---|---|
| `modules/microsite/` | Composite module. Reads `microsite.yaml` + the OpenAPI spec |
| `modules/placeholders/` | Stand-ins for the in-house modules (see its README) |
| `schema/microsite.schema.json` | Manifest schema |
| `scripts/validate_manifest.py` | Schema + cross-file checks, run by `make validate` |
| `policy/` | Conftest policy run on every plan, with tests |

Run the module tests (AWS is mocked, no credentials needed):

```sh
make tf-test
conftest verify --policy platform/policy
```

## Settings the module reads from SSM

Sites never hold platform IDs. The module looks them up from Parameter
Store under `/microsite-platform` (override with `platform_ssm_prefix`).
All are `String` parameters holding JSON, except the OIDC one.

### `/microsite-platform/<env>/config`

```json
{
  "log_retention_days": 30,
  "alarm_topic_arn": "arn:aws:sns:...:microsite-alarms",
  "cognito_user_pool_arn": "arn:aws:cognito-idp:...",
  "public": {
    "zone_name": "dev.apps.example.com",
    "zone_id": "Z...",
    "certificate_arn": "arn:aws:acm:us-east-1:...",
    "waf_acl_arn": "arn:aws:wafv2:us-east-1:...:global/webacl/..."
  },
  "internal": {
    "zone_name": "dev.apps.example.internal",
    "zone_id": "Z...",
    "certificate_arn": "arn:aws:acm:<region>:...",
    "alb_listener_arn": "arn:aws:elasticloadbalancing:...:listener/app/...",
    "alb_dns_name": "internal-sites-....elb.amazonaws.com",
    "alb_zone_id": "Z...",
    "s3_vpce_id": "vpce-...",
    "execute_api_vpce_id": "vpce-..."
  }
}
```

The public certificate must cover `*.<public zone_name>` and live in
us-east-1. The internal certificate must cover `*.<internal zone_name>` and
already be on the shared ALB's HTTPS listener. Prod `domain` values in
manifests need to be covered too.

### `/microsite-platform/<env>/oidc` (SecureString)

```json
{
  "issuer": "https://idp.example.com",
  "authorization_endpoint": "https://idp.example.com/authorize",
  "token_endpoint": "https://idp.example.com/token",
  "user_info_endpoint": "https://idp.example.com/userinfo",
  "client_id": "...",
  "client_secret": "..."
}
```

The client secret ends up in Terraform state, as with any ALB OIDC rule;
the state bucket must be locked down accordingly.

### `/microsite-platform/vpc/<alias>`

```json
{ "vpc_id": "vpc-...", "subnet_ids": ["subnet-a", "subnet-b"] }
```

Private subnets in at least two AZs. The VPC needs interface endpoints for
whatever functions call (Secrets Manager, SSM, KMS, STS, Logs, X-Ray) and
gateway endpoints for S3 and DynamoDB.

### `/microsite-platform/egress/<name>`

```json
{
  "client_security_group_id": "sg-...",
  "iam_statements": [
    { "actions": ["rds-db:connect"], "resources": ["arn:aws:rds-db:...:dbuser:.../claims_app"] }
  ]
}
```

A function that lists the target gets the client security group attached
(the target already allows it in) and the IAM statements on its role. NAT
egress to the internet is just another target whose client group allows
it, so it gets the same review.
