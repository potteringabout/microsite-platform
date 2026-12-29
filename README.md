# Microsite platform

The platform team's half of the microsite framework: the composite Terraform
module, the manifest schema and validator, the plan policy and the reusable
deploy workflow. Site repos (copied from `microsite-template`) pin a release
of this repo; they never copy its contents.

| Path | What |
|---|---|
| `.github/workflows/microsite.yml` | Reusable workflow sites call: build, plan, policy, apply, publish, smoke |
| `main.tf` | Root config the workflow runs, pointed at a site checkout via `site_root` |
| `modules/microsite/` | Composite module. Reads `microsite.yaml` + the OpenAPI spec |
| `modules/placeholders/` | Stand-ins for the in-house modules (see its README) |
| `schema/microsite.schema.json` | Manifest schema |
| `scripts/validate_manifest.py` | Schema + cross-file checks, run by a site's `make validate` |
| `policy/` | Conftest policy run on every plan, with tests |
| `.github/workflows/platform-checks.yml` | Checks for this repo |

## How sites use it

A site's `deploy.yml` calls the workflow at a tag, and grants
`id-token: write`; its `Makefile` clones the same tag into `.platform/` for
`make validate`:

```yaml
permissions:
  id-token: write
  contents: read
jobs:
  dev:
    uses: potteringabout/microsite-platform/.github/workflows/microsite.yml@v1.2.0
    with:
      environment: dev
```

The workflow checks this repo out at the commit it was itself called from
(`job_workflow_sha` in the job's OIDC token), so the workflow and the
Terraform it runs are always the same release. Before v1.2.0 callers also
passed `platform_ref` and `platform_token`; both are now ignored and can be
deleted.

Optional inputs: `instance` (a parallel copy such as `pr-42`), `destroy`
(tear the instance down), `plan_only` (build, plan and policy-check, then
stop; the plan is written to the job summary) and `smoke_runner`.

In each job the site is checked out at the workspace root and this repo at
`.platform/`; Terraform runs in `.platform/` with
`-var site_root=$GITHUB_WORKSPACE`.

### AWS accounts

The workflow's OIDC role is in an identity account, which also holds the
Terraform state bucket. State for each site is at
`potteringabout/<repo>/<environment>/terraform.tfstate`, with previews and
other instances at `potteringabout/<repo>/<environment>/<instance>/terraform.tfstate`.
After init, the AWS provider assumes a role in the target account, and the
frontend publish step does the same.

Each GitHub environment sets `AWS_ROLE_ARN`, `AWS_REGION`, `TF_STATE_BUCKET`
and `AWS_TARGET_ACCOUNT_ID`, and optionally `TF_STATE_REGION` and
`AWS_TARGET_ROLE_NAME` (default `microsite-deploy`). The target role must
trust the identity role (`sts:AssumeRole`), and the SSM settings below live
in the target account.

This repo is public, so anyone can call the workflow; only the identity
role's trust policy decides who gets AWS credentials. Trust GitHub's OIDC
provider only for this workflow, from your own repos:

```json
"Condition": {
  "StringEquals": { "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
                    "token.actions.githubusercontent.com:repository_owner": "potteringabout" },
  "StringLike":   { "token.actions.githubusercontent.com:job_workflow_ref":
                    "potteringabout/microsite-platform/.github/workflows/microsite.yml@refs/tags/v*" }
}
```

Without the `job_workflow_ref` condition, a site repo could add its own
workflow, assume the role and run anything the role allows.

### Static sites

A manifest with no `api`, `functions` or `vpc` is a static site (since
v1.1.0): just the bucket and the front door.

```yaml
name: team-handbook
owner: docs-team
exposure: internal
```

| | With an API | Static |
|---|---|---|
| Public | CloudFront (S3 + `/api/*` origins), WAF, regional API, Lambdas | CloudFront (S3 only), WAF |
| Internal | ALB rules for `/` and `/api/*`, private API + domain, Lambdas | ALB rules for `/` only, S3 endpoint target |

`api` and `functions` go together, and `api` needs `vpc`; the schema
enforces both. Adding an API to a static site later is just adding the
three keys.

### Sign-in

The manifest's top-level `auth` (since v1.1.0) says who can use the site:

| `auth` | Internal sites | Public sites |
|---|---|---|
| `corporate` | Default. Corporate IdP at the ALB (`authenticate-oidc`) | Not allowed |
| `cognito` | Shared Cognito pool at the ALB (`authenticate-cognito`), pages and API | Browser signs in (code + PKCE); API Gateway checks the token. Needs an `api` |
| `none` | Not allowed | Default. Anyone |

With `cognito`, each site instance gets its own app client in the shared
pool, so every hostname, previews included, has its own callback URL. The
API has a Cognito authoriser on every operation that checks an **access
token** with the `openid` scope. Public browsers send it in
`Authorization`; behind the ALB it arrives in `x-amzn-oidc-accesstoken`.
Either way, handlers read the claims from
`event.requestContext.authorizer.claims`.

After each deploy the pipeline writes `/site-config.json` into the site
(`frontend_config` output), uncached:

```json
{ "exposure": "public", "auth": "cognito",
  "cognito": { "domain": "login.dev.apps.example.com", "client_id": "...", "scopes": ["openid", "email", "profile"] } }
```

`cognito` is set only where the browser signs in itself. The file name is
the platform's: sites should not ship their own `site-config.json`.

`api.auth: cognito`, the pre-v1.1.0 spelling, still means `auth: cognito`
on a public site. It now needs the access token, not the ID token.

### Frontend: built or plain files

`frontend.output` (default `web/dist`) is the folder that gets published.
It is either what `npm run build` in `web/` produces, or, with no
`web/package.json`, a folder of plain HTML, CSS and images committed as-is:

```yaml
frontend:
  output: site      # site/index.html, site/about.html, ...
```

The build fails if the folder has no `index.html`. Files are published
with three cache rules:

| Files | Cache-Control | Why |
|---|---|---|
| `assets/*` | `max-age=31536000, immutable` | Vite content-hashes everything here |
| `*.html` | `no-cache` | New pages show on the next request |
| everything else | `max-age=300` | Plain CSS, images, favicon: not hashed |

Only put content-hashed files in `assets/`. Public sites also invalidate
CloudFront (`/*`) on every deploy.

Two routing limits apply to plain multi-page sites. On public sites, any
path without a `.` is served `index.html` (for client-side routes), so link
to `/about.html`, not `/about` or `/about/`. On internal sites, S3 behind
the ALB does not serve `docs/index.html` for `/docs/`, so the same advice
holds.

### Internal front door

Sign-in on internal sites happens at the shared ALB, so the ALB must be the
only way to reach a site's bucket and private API. Their policies check
`aws:SourceVpce`, which anything that can reach those VPC endpoints passes.
So the platform's S3 and execute-api interface endpoints (`s3_vpce_id`,
`execute_api_vpce_id` below) must:

- be used by the ALB only, not shared with other workloads, and
- have a security group that allows 443 only from the ALB's security group.

Functions reach S3 through the VPC's S3 gateway endpoint, not this one.

The shared ALB allows 100 rules and 100 target groups by default. Each
internal site instance uses 2 or 3 rules and 1 or 2 target groups, so
watch the quotas as previews pile up.

### Public API

On public sites, CloudFront sends an API key (`x-api-key`, generated per
site and kept in state) to the regional API, and every operation requires
it. Calls straight to the `execute-api` URL get 403, so they cannot skip
CloudFront and its WAF.

## Releasing

Tag releases `vMAJOR.MINOR.PATCH` and push the tag. Sites upgrade by bumping
the `@ref` in their workflows and `PLATFORM_REF` in their `Makefile`
together. Sites pin tags, so protect `v*` tags with a ruleset that blocks
updates and deletion. A change to the schema or policy that existing
manifests may fail is a major version.

## Testing

AWS is mocked, no credentials needed:

```sh
make test   # terraform validate + module tests + conftest verify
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
  "cognito_domain": "login.dev.apps.example.com",
  "cognito_identity_providers": ["COGNITO"],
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

The `cognito_*` keys are needed only by sites with `auth: cognito`.
`cognito_domain` is the pool's full sign-in hostname (a custom domain or
`<prefix>.auth.<region>.amazoncognito.com`). `cognito_identity_providers`
is optional and defaults to `["COGNITO"]`; name a federated IdP here to
offer corporate sign-in through Cognito. The pool must be in the target
account and region, because the ALB and the authoriser use it directly.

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
