terraform {
  # Terraform 1.6 or later, or OpenTofu 1.6 or later. Don't use features newer than 1.6 (cross-variable validation,
  # write-only arguments, ephemeral resources): customers run whichever version they have.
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
}
