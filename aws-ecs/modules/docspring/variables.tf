# --- Naming and the app ---------------------------------------------------------------------------------------------

variable "name" {
  description = "A short name for this install. Every resource name starts with it."
  type        = string
  default     = "docspring"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,18}[a-z0-9]$", var.name))
    error_message = "name must be 3 to 20 lowercase letters, digits and dashes, starting with a letter."
  }
}

variable "domain_name" {
  description = "The host name people use to reach DocSpring, such as docspring.example.com (DOCSPRING_DOMAIN_NAME)."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$", var.domain_name))
    error_message = "domain_name must be a lowercase host name without a scheme or port, such as docspring.example.com."
  }
}

variable "image_repository" {
  description = "The DocSpring Enterprise image, without a tag. Change it only if you copy the image to your own registry."
  type        = string
  default     = "docspringcom/docspring-enterprise"
}

variable "image_tag" {
  description = "The release to run: the version DocSpring lists at https://docspring.com/enterprise-releases, such as c648191044. Pin a version; don't use latest in production."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$", var.image_tag))
    error_message = "image_tag must be a Docker image tag, such as c648191044."
  }
}

variable "registry_username" {
  description = "The Docker Hub username DocSpring sent with your license key. Leave it null only if image_repository is a registry your tasks can pull from without credentials (such as your own ECR repository)."
  type        = string
  default     = null
}

variable "registry_password" {
  description = "The Docker Hub access token DocSpring sent with your license key."
  type        = string
  default     = null
  sensitive   = true
}

variable "license_key" {
  description = "Your DocSpring Enterprise license key (DOCSPRING_LICENSE)."
  type        = string
  sensitive   = true

  validation {
    condition     = length(var.license_key) > 0
    error_message = "license_key is required."
  }
}

variable "admin_email" {
  description = "The first admin user's email address. The release command creates this user on an empty database."
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.admin_email))
    error_message = "admin_email must be an email address."
  }
}

variable "admin_password" {
  description = "The first admin user's password. Change it after you sign in."
  type        = string
  sensitive   = true

  validation {
    condition     = length(var.admin_password) >= 12
    error_message = "admin_password must be at least 12 characters."
  }
}

variable "secret_key_base" {
  description = "Leave null to generate one. Set it only when you move an existing install here (128 hex characters, from openssl rand -hex 64)."
  type        = string
  default     = null
  sensitive   = true

  validation {
    condition     = var.secret_key_base == null || can(regex("^[0-9a-f]{128}$", var.secret_key_base))
    error_message = "secret_key_base must be 128 lowercase hex characters (openssl rand -hex 64)."
  }
}

variable "submission_data_encryption_key" {
  description = "Leave null to generate one. Set it only when you move an existing install here: it must be the key that install uses, or its stored data can't be read (64 hex characters, from openssl rand -hex 32)."
  type        = string
  default     = null
  sensitive   = true

  validation {
    condition     = var.submission_data_encryption_key == null || can(regex("^[0-9a-f]{64}$", var.submission_data_encryption_key))
    error_message = "submission_data_encryption_key must be 64 lowercase hex characters (openssl rand -hex 32)."
  }
}

variable "extra_environment" {
  description = "Other settings that aren't secret, such as DOCSPRING_FROM_EMAIL. Every setting: https://docspring.com/docs/enterprise/configuration/environment-variables/"
  type        = map(string)
  default     = {}

  validation {
    condition = alltrue([for k in keys(var.extra_environment) : !contains([
      "DATABASE_URL", "REDIS_URL", "SECRET_KEY_BASE", "DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY", "DOCSPRING_LICENSE",
      "DOCSPRING_ADMIN_EMAIL", "DOCSPRING_ADMIN_PASSWORD", "DOCSPRING_DOMAIN_NAME", "DOCSPRING_AWS_UPLOADS_S3_BUCKET",
      "DOCSPRING_AWS_UPLOADS_S3_REGION", "PORT",
    ], k)])
    error_message = "extra_environment can't set a variable the module sets: use domain_name, license_key, admin_email, admin_password, secret_key_base or submission_data_encryption_key instead."
  }

  validation {
    condition     = alltrue([for k in keys(var.extra_environment) : can(regex("^[A-Za-z_][A-Za-z0-9_]*$", k))])
    error_message = "extra_environment keys must be environment variable names."
  }
}

variable "extra_secrets" {
  description = "Other secret settings, such as DOCSPRING_POSTMARK_API_TOKEN or DOCSPRING_SMTP_PASSWORD. They're stored in Secrets Manager with the generated secrets."
  type        = map(string)
  default     = {}
  sensitive   = true

  validation {
    condition = alltrue([for k in keys(var.extra_secrets) : !contains([
      "DATABASE_URL", "REDIS_URL", "SECRET_KEY_BASE", "DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY", "DOCSPRING_LICENSE",
      "DOCSPRING_ADMIN_EMAIL", "DOCSPRING_ADMIN_PASSWORD", "DOCSPRING_DOMAIN_NAME", "DOCSPRING_AWS_UPLOADS_S3_BUCKET",
      "DOCSPRING_AWS_UPLOADS_S3_REGION", "PORT",
    ], k) && can(regex("^[A-Za-z_][A-Za-z0-9_]*$", k))])
    error_message = "extra_secrets keys must be environment variable names that the module doesn't already set."
  }
}

# --- ECS ------------------------------------------------------------------------------------------------------------

variable "cpu_architecture" {
  description = "ARM64 (Graviton, about 20% cheaper) or X86_64. The image is built for both."
  type        = string
  default     = "ARM64"

  validation {
    condition     = contains(["ARM64", "X86_64"], var.cpu_architecture)
    error_message = "cpu_architecture must be ARM64 or X86_64."
  }
}

variable "task_sizes" {
  description = "CPU units and memory (MiB) per task, to override the defaults (see local.default_task_sizes). Keys: web, worker, worker_gj, release, hourly, daily, weekly. Each pair must be a valid Fargate size."
  type = map(object({
    cpu    = number
    memory = number
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.task_sizes) : contains(["web", "worker", "worker_gj", "release", "hourly", "daily", "weekly"], k)])
    error_message = "task_sizes keys must be web, worker, worker_gj, release, hourly, daily or weekly."
  }
}

variable "web_min_count" {
  description = "The fewest web tasks. Autoscaling adds more up to web_max_count."
  type        = number
  default     = 2
}

variable "web_max_count" {
  description = "The most web tasks autoscaling runs."
  type        = number
  default     = 6
}

variable "web_cpu_target" {
  description = "The average CPU use (percent) autoscaling keeps the web service at."
  type        = number
  default     = 60
}

variable "worker_min_count" {
  description = "The fewest worker (Sidekiq) tasks. Autoscaling adds more up to worker_max_count."
  type        = number
  default     = 2
}

variable "worker_max_count" {
  description = "The most worker tasks autoscaling runs."
  type        = number
  default     = 6
}

variable "worker_cpu_target" {
  description = "The average CPU use (percent) autoscaling keeps the worker service at."
  type        = number
  default     = 70
}

variable "worker_gj_count" {
  description = "How many worker_gj (GoodJob) tasks to run."
  type        = number
  default     = 1
}

variable "enable_ecs_exec" {
  description = "Allow ECS Exec into running tasks (a shell or Rails console). Who can use it is controlled by the ecs:ExecuteCommand IAM permission."
  type        = bool
  default     = true
}

variable "container_insights" {
  description = "CloudWatch Container Insights for the cluster: disabled, enabled or enhanced. It adds CloudWatch charges."
  type        = string
  default     = "disabled"

  validation {
    condition     = contains(["disabled", "enabled", "enhanced"], var.container_insights)
    error_message = "container_insights must be disabled, enabled or enhanced."
  }
}

variable "log_retention_days" {
  description = "How long CloudWatch keeps each service's logs, in days."
  type        = number
  default     = 30

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.log_retention_days)
    error_message = "log_retention_days must be a value CloudWatch Logs accepts, such as 30, 90 or 365."
  }
}

# --- Network --------------------------------------------------------------------------------------------------------

variable "vpc_id" {
  description = "Leave null to create a VPC. Set it, with public_subnet_ids and private_subnet_ids, to use an existing one."
  type        = string
  default     = null
}

variable "public_subnet_ids" {
  description = "With vpc_id: the public subnets (two or more AZs) for the load balancer."
  type        = list(string)
  default     = []
}

variable "private_subnet_ids" {
  description = "With vpc_id: the private subnets (two or more AZs) for the tasks, database and Redis. They need a route to the internet (a NAT gateway) to pull the image and reach api.docspring.com."
  type        = list(string)
  default     = []
}

variable "vpc_cidr" {
  description = "The new VPC's address range."
  type        = string
  default     = "10.0.0.0/16"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0)) && tonumber(split("/", var.vpc_cidr)[1]) <= 20
    error_message = "vpc_cidr must be an IPv4 range of /20 or larger."
  }
}

variable "az_count" {
  description = "How many availability zones the new VPC spans (2 or 3)."
  type        = number
  default     = 2

  validation {
    condition     = contains([2, 3], var.az_count)
    error_message = "az_count must be 2 or 3."
  }
}

variable "one_nat_gateway_per_az" {
  description = "One NAT gateway per AZ (survives an AZ outage, costs more) instead of one for the whole VPC."
  type        = bool
  default     = false
}

# --- Load balancer, certificate and DNS -----------------------------------------------------------------------------

variable "certificate_arn" {
  description = "An ACM certificate for domain_name in this region. Leave null to have the module create one, which needs route53_zone_id."
  type        = string
  default     = null
}

variable "route53_zone_id" {
  description = "A Route 53 hosted zone for domain_name. The module then creates and validates the certificate (unless certificate_arn is set) and, with create_dns_record, the DNS record."
  type        = string
  default     = null
}

variable "create_dns_record" {
  description = "With route53_zone_id: create an alias record for domain_name that points at the load balancer."
  type        = bool
  default     = true
}

variable "alb_internal" {
  description = "Make the load balancer internal (reachable only from your network) instead of internet-facing."
  type        = bool
  default     = false
}

variable "alb_ingress_cidr_blocks" {
  description = "The IPv4 ranges that can reach the load balancer on ports 80 and 443."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "alb_idle_timeout" {
  description = "Seconds the load balancer keeps an idle connection open. At least 240: Enterprise requests can run for 210 seconds (the Admin API's synchronous imports and exports)."
  type        = number
  default     = 240

  validation {
    condition     = var.alb_idle_timeout >= 240 && var.alb_idle_timeout <= 4000
    error_message = "alb_idle_timeout must be between 240 and 4000 seconds."
  }
}

variable "deletion_protection" {
  description = "Deletion protection on the database and the load balancer. Turn it off (and apply) before terraform destroy."
  type        = bool
  default     = true
}

# --- Database -------------------------------------------------------------------------------------------------------

variable "db_instance_class" {
  description = "The RDS instance class."
  type        = string
  default     = "db.t4g.medium"
}

variable "db_engine_version" {
  description = "The PostgreSQL version. A major version (17) gets the latest minor version, and minor upgrades are applied in the maintenance window."
  type        = string
  default     = "17"
}

variable "db_allocated_storage" {
  description = "The database's starting storage in GiB."
  type        = number
  default     = 50
}

variable "db_max_allocated_storage" {
  description = "RDS grows the storage on its own up to this many GiB."
  type        = number
  default     = 500
}

variable "db_multi_az" {
  description = "Keep a standby database in a second AZ that RDS fails over to. Doubles the database cost."
  type        = bool
  default     = false
}

variable "db_backup_retention_days" {
  description = "How many days of automated backups (point-in-time recovery) RDS keeps."
  type        = number
  default     = 7

  validation {
    condition     = var.db_backup_retention_days >= 7 && var.db_backup_retention_days <= 35
    error_message = "db_backup_retention_days must be between 7 and 35."
  }
}

# --- Redis (Valkey) -------------------------------------------------------------------------------------------------

variable "redis_node_type" {
  description = "The ElastiCache node type."
  type        = string
  default     = "cache.t4g.small"
}

variable "redis_engine_version" {
  description = "The Valkey version."
  type        = string
  default     = "8.0"

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+$", var.redis_engine_version))
    error_message = "redis_engine_version must be a major.minor version, such as 8.0."
  }
}

variable "redis_multi_az" {
  description = "Run a replica in a second AZ that ElastiCache fails over to. Doubles the Redis cost."
  type        = bool
  default     = false
}

variable "redis_snapshot_retention_days" {
  description = "How many days of daily Redis snapshots to keep (0 turns them off)."
  type        = number
  default     = 1
}

# --- S3 -------------------------------------------------------------------------------------------------------------

variable "s3_noncurrent_version_expiration_days" {
  description = "Days the bucket keeps a file's old versions (after it's replaced or deleted) before removing them."
  type        = number
  default     = 30
}

variable "tags" {
  description = "Tags for every resource the module creates."
  type        = map(string)
  default     = {}
}
