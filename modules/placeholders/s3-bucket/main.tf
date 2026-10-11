# PLACEHOLDER for the in-house S3 module. See ../README.md.
# The bucket policy is attached by the caller because it depends on the
# front door (CloudFront OAC or the S3 VPC endpoint).

resource "aws_s3_bucket" "this" {
  bucket        = var.bucket_name
  force_destroy = true # contents are build output, redeployable at any time
  tags          = var.tags
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket                  = aws_s3_bucket.this.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = aws_s3_bucket.this.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}
