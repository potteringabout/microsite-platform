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

A site's `deploy.yml` calls the workflow at a tag and passes the same tag as
`platform_ref`; its `Makefile` clones that tag into `.platform/` for
`make validate`:

```yaml
uses: potteringabout/microsite-platform/.github/workflows/microsite.yml@v1.0.0
with:
  platform_ref: v1.0.0
  environment: dev
secrets:
  platform_token: ${{ secrets.PLATFORM_REPO_TOKEN }}
```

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

### Private repo access

While this repo is private:

- Settings → Actions → General → **Access**: allow repositories in the
  organisation, so sites can call the workflow.
- Sites pass `platform_token`: a token (ideally a GitHub App installation
  token) with read access to this repo. A site's own `GITHUB_TOKEN` cannot
  check out another private repo.

## Releasing

Tag releases `vMAJOR.MINOR.PATCH` and push the tag. Sites upgrade by bumping
the `@ref` and `platform_ref` in `deploy.yml` and `PLATFORM_REF` in their
`Makefile` together. A change to the schema or policy that existing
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
