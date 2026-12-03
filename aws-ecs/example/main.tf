terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # The state holds the generated secrets (the database password, SECRET_KEY_BASE, the encryption key). Keep it in an
  # encrypted S3 bucket that only your administrators can read, not on a laptop. Create the bucket first, then
  # uncomment this and run `terraform init -migrate-state`. use_lockfile needs Terraform 1.10 or OpenTofu 1.10; on
  # older versions use dynamodb_table instead.
  #
  # backend "s3" {
  #   bucket       = "example-terraform-state"
  #   key          = "docspring/terraform.tfstate"
  #   region       = "us-east-1"
  #   encrypt      = true
  #   use_lockfile = true
  # }
}

provider "aws" {
  region = var.region
  # An AWS CLI profile (SSO or an assumed role): `aws sso login --profile <name>` first. Leave it null to use
  # AWS_PROFILE or the default credentials. Don't use IAM user access keys.
  profile = var.aws_profile

  default_tags {
    tags = {
      Application = "DocSpring Enterprise"
      ManagedBy   = "Terraform"
    }
  }
}

module "docspring" {
  source = "../modules/docspring"

  name        = var.name
  domain_name = var.domain_name

  image_tag         = var.image_tag
  registry_username = var.registry_username
  registry_password = var.registry_password
  license_key       = var.license_key

  admin_email    = var.admin_email
  admin_password = var.admin_password

  route53_zone_id = var.route53_zone_id
  certificate_arn = var.certificate_arn

  cpu_architecture    = var.cpu_architecture
  db_multi_az         = var.db_multi_az
  redis_multi_az      = var.redis_multi_az
  deletion_protection = var.deletion_protection

  extra_environment = var.extra_environment
  extra_secrets     = var.extra_secrets
}
