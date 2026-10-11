# Placeholder modules

**These stand in for the platform team's own Terraform modules.** They are
deliberately thin so the composite `microsite` module can be planned and
reviewed end to end before it is wired to the real ones.

To swap one out, change the `source` in `../microsite/*.tf` (each call is
marked `PLACEHOLDER`) and map the inputs onto the in-house module's
interface. The outputs the composite module reads are listed in each
placeholder's `outputs.tf`; those are the only contract that matters.

| Placeholder        | Used for                                   | Replace with           |
|--------------------|--------------------------------------------|------------------------|
| `lambda-function`  | Each function in `microsite.yaml`          | In-house Lambda module |
| `api-gateway-rest` | The site's REST API (regional or private)  | In-house API Gateway   |
| `cloudfront-site`  | Public front door                          | In-house CloudFront    |
| `s3-bucket`        | Frontend asset bucket                      | In-house S3 module     |
