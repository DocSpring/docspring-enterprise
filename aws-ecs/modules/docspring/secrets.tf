# The app's secrets, in one Secrets Manager secret (a JSON object). Each task gets them as environment variables
# through the container definition's `secrets`, read when the task starts: after a change, scripts/deploy restarts
# the services. The generated values are also in the Terraform state, so keep the state encrypted and restricted.

# SECRET_KEY_BASE: 64 random bytes as 128 hex characters (openssl rand -hex 64)
resource "random_id" "secret_key_base" {
  byte_length = 64
}

# DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY: 32 random bytes as 64 hex characters (openssl rand -hex 32). It encrypts
# stored data and must never change: back it up somewhere outside AWS too (README.md).
resource "random_id" "submission_data_encryption_key" {
  byte_length = 32
}

locals {
  database_url = "postgres://${aws_db_instance.this.username}:${random_password.db.result}@${aws_db_instance.this.address}:${aws_db_instance.this.port}/${aws_db_instance.this.db_name}?sslmode=require"
  redis_url    = "rediss://:${random_password.redis.result}@${aws_elasticache_replication_group.this.primary_endpoint_address}:6379/0"

  app_secrets = merge(var.extra_secrets, {
    DATABASE_URL                             = local.database_url
    REDIS_URL                                = local.redis_url
    SECRET_KEY_BASE                          = coalesce(var.secret_key_base, random_id.secret_key_base.hex)
    DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY = coalesce(var.submission_data_encryption_key, random_id.submission_data_encryption_key.hex)
    DOCSPRING_LICENSE                        = var.license_key
    DOCSPRING_ADMIN_PASSWORD                 = var.admin_password
  })

  # The names aren't secret, only the values
  app_secret_names = sort(concat(
    nonsensitive(keys(var.extra_secrets)),
    ["DATABASE_URL", "REDIS_URL", "SECRET_KEY_BASE", "DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY", "DOCSPRING_LICENSE", "DOCSPRING_ADMIN_PASSWORD"],
  ))

  use_registry_credentials = var.registry_username != null
}

# Encrypted with Secrets Manager's AWS managed key: a customer managed key would add cost and key policy upkeep, and
# access is already limited to the task execution role by IAM.
#trivy:ignore:AVD-AWS-0098
resource "aws_secretsmanager_secret" "app" {
  name_prefix             = "${var.name}/app-"
  description             = "DocSpring Enterprise settings (DATABASE_URL, REDIS_URL, keys and the license)"
  recovery_window_in_days = 30
  tags                    = local.tags
}

resource "aws_secretsmanager_secret_version" "app" {
  secret_id     = aws_secretsmanager_secret.app.id
  secret_string = jsonencode(local.app_secrets)
}

# The Docker Hub credentials ECS pulls the private image with (repositoryCredentials). ECS wants exactly these two keys.
#trivy:ignore:AVD-AWS-0098
resource "aws_secretsmanager_secret" "registry" {
  count = local.use_registry_credentials ? 1 : 0

  name_prefix             = "${var.name}/registry-"
  description             = "Docker Hub credentials for the DocSpring Enterprise image"
  recovery_window_in_days = 30
  tags                    = local.tags
}

resource "aws_secretsmanager_secret_version" "registry" {
  count = local.use_registry_credentials ? 1 : 0

  secret_id = aws_secretsmanager_secret.registry[0].id
  secret_string = jsonencode({
    username = var.registry_username
    password = var.registry_password
  })

  lifecycle {
    precondition {
      condition     = var.registry_password != null
      error_message = "Set registry_password (the Docker Hub access token) with registry_username."
    }
  }
}
