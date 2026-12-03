# PostgreSQL, Redis (Valkey) and the S3 bucket for uploaded and generated files.

# --- PostgreSQL -----------------------------------------------------------------------------------------------------

# Terraform generates the password instead of RDS managing it in Secrets Manager (manage_master_user_password). RDS
# rotates a managed password every 7 days at most (the schedule can be lengthened, not turned off), and the app reads
# DATABASE_URL once when a task starts, so after a rotation every new connection would fail until the tasks restarted.
# Letters and digits only, so it needs no escaping in DATABASE_URL. It's in the Terraform state, like the other
# generated secrets: keep the state encrypted and access to it restricted (README.md).
resource "random_password" "db" {
  length  = 40
  special = false
}

resource "aws_db_subnet_group" "this" {
  name       = var.name
  subnet_ids = local.private_subnet_ids
  tags       = local.tags
}

# Performance Insights is left off (it's being replaced by CloudWatch Database Insights), and the app signs in with a
# password, not IAM database authentication.
#trivy:ignore:AVD-AWS-0133
#trivy:ignore:AVD-AWS-0176
resource "aws_db_instance" "this" {
  identifier = var.name

  engine                     = "postgres"
  engine_version             = var.db_engine_version
  auto_minor_version_upgrade = true
  instance_class             = var.db_instance_class
  multi_az                   = var.db_multi_az

  db_name  = "docspring"
  username = "docspring"
  password = random_password.db.result

  allocated_storage     = var.db_allocated_storage
  max_allocated_storage = var.db_max_allocated_storage
  storage_type          = "gp3"
  storage_encrypted     = true

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false

  backup_retention_period   = var.db_backup_retention_days
  backup_window             = "05:00-06:00"
  maintenance_window        = "sun:06:30-sun:07:30"
  copy_tags_to_snapshot     = true
  deletion_protection       = var.deletion_protection
  skip_final_snapshot       = false
  final_snapshot_identifier = "${var.name}-final"

  tags = local.tags
}

# --- Redis (Valkey) -------------------------------------------------------------------------------------------------

# Letters and digits only: ElastiCache refuses some punctuation, and it goes in REDIS_URL unescaped
resource "random_password" "redis" {
  length  = 64
  special = false
}

resource "aws_elasticache_subnet_group" "this" {
  name       = var.name
  subnet_ids = local.private_subnet_ids
  tags       = local.tags
}

# Sidekiq's queues live in Redis: it must never evict keys to free memory
resource "aws_elasticache_parameter_group" "this" {
  name   = "${var.name}-valkey${split(".", var.redis_engine_version)[0]}"
  family = "valkey${split(".", var.redis_engine_version)[0]}"
  tags   = local.tags

  parameter {
    name  = "maxmemory-policy"
    value = "noeviction"
  }
}

resource "aws_elasticache_replication_group" "this" {
  replication_group_id = var.name
  description          = "DocSpring Enterprise"

  engine               = "valkey"
  engine_version       = var.redis_engine_version
  node_type            = var.redis_node_type
  port                 = 6379
  parameter_group_name = aws_elasticache_parameter_group.this.name

  num_cache_clusters         = var.redis_multi_az ? 2 : 1
  automatic_failover_enabled = var.redis_multi_az
  multi_az_enabled           = var.redis_multi_az

  subnet_group_name  = aws_elasticache_subnet_group.this.name
  security_group_ids = [aws_security_group.redis.id]

  at_rest_encryption_enabled = true
  transit_encryption_enabled = true
  auth_token                 = random_password.redis.result
  auth_token_update_strategy = "ROTATE"

  snapshot_retention_limit   = var.redis_snapshot_retention_days
  snapshot_window            = "04:30-05:30"
  maintenance_window         = "sun:07:30-sun:08:30"
  auto_minor_version_upgrade = true

  tags = local.tags
}

# --- S3 -------------------------------------------------------------------------------------------------------------

resource "random_id" "bucket_suffix" {
  byte_length = 4
}

# Encrypted with S3's own keys (SSE-S3). A customer managed KMS key would add cost and KMS permissions without
# narrowing who can read the files: only the task role can. Access logging isn't turned on: it needs a second bucket,
# and CloudTrail data events cover the same ground for installs that need it.
#trivy:ignore:AVD-AWS-0089
#trivy:ignore:AVD-AWS-0132
resource "aws_s3_bucket" "uploads" {
  bucket = "${var.name}-uploads-${random_id.bucket_suffix.hex}"
  tags   = local.tags
}

resource "aws_s3_bucket_ownership_controls" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "uploads" {
  bucket                  = aws_s3_bucket.uploads.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  versioning_configuration {
    status = "Enabled"
  }
}

#trivy:ignore:AVD-AWS-0132
resource "aws_s3_bucket_server_side_encryption_configuration" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  rule {
    id     = "expire-old-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.s3_noncurrent_version_expiration_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  rule {
    id     = "remove-expired-delete-markers"
    status = "Enabled"

    filter {}

    expiration {
      expired_object_delete_marker = true
    }
  }

  depends_on = [aws_s3_bucket_versioning.uploads]
}

# Browsers upload template files straight to the bucket (reference/deployment.yml, s3_cors)
resource "aws_s3_bucket_cors_configuration" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  cors_rule {
    allowed_methods = ["GET", "PUT", "POST"]
    allowed_headers = ["Authorization", "cache-control", "x-requested-with", "content-type"]
    allowed_origins = ["https://${var.domain_name}"]
    max_age_seconds = 3000
  }
}

data "aws_iam_policy_document" "uploads_bucket" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.uploads.arn,
      "${aws_s3_bucket.uploads.arn}/*",
    ]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "uploads" {
  bucket = aws_s3_bucket.uploads.id
  policy = data.aws_iam_policy_document.uploads_bucket.json

  depends_on = [aws_s3_bucket_public_access_block.uploads]
}
