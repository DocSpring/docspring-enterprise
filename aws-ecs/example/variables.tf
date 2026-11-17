# The settings most installs change. Every other module setting has a default: see ../modules/docspring/variables.tf,
# and pass any of them to the module in main.tf.

variable "region" {
  description = "The AWS region to install in."
  type        = string
}

variable "aws_profile" {
  description = "The AWS CLI profile to use (SSO or an assumed role). Null uses AWS_PROFILE or the default credentials."
  type        = string
  default     = null
}

variable "name" {
  description = "A short name for this install. Every resource name starts with it."
  type        = string
  default     = "docspring"
}

variable "domain_name" {
  description = "The host name people use to reach DocSpring, such as docspring.example.com."
  type        = string
}

variable "route53_zone_id" {
  description = "A Route 53 hosted zone for domain_name: the module creates the certificate and the DNS record in it."
  type        = string
  default     = null
}

variable "certificate_arn" {
  description = "An existing ACM certificate for domain_name, if you don't use route53_zone_id."
  type        = string
  default     = null
}

variable "image_tag" {
  description = "The DocSpring Enterprise release, such as c648191044 (https://docspring.com/enterprise-releases)."
  type        = string
}

variable "registry_username" {
  description = "The Docker Hub username DocSpring sent you."
  type        = string
}

variable "registry_password" {
  description = "The Docker Hub access token DocSpring sent you."
  type        = string
  sensitive   = true
}

variable "license_key" {
  description = "Your DocSpring Enterprise license key."
  type        = string
  sensitive   = true
}

variable "admin_email" {
  description = "The first admin user's email address."
  type        = string
}

variable "admin_password" {
  description = "The first admin user's password. Change it after you sign in."
  type        = string
  sensitive   = true
}

variable "cpu_architecture" {
  description = "ARM64 (Graviton) or X86_64."
  type        = string
  default     = "ARM64"
}

variable "db_multi_az" {
  description = "A standby database in a second AZ."
  type        = bool
  default     = false
}

variable "redis_multi_az" {
  description = "A Redis replica in a second AZ."
  type        = bool
  default     = false
}

variable "deletion_protection" {
  description = "Deletion protection on the database and load balancer."
  type        = bool
  default     = true
}

variable "extra_environment" {
  description = "Other settings that aren't secret."
  type        = map(string)
  default     = {}
}

variable "extra_secrets" {
  description = "Other secret settings, such as an email provider's API token."
  type        = map(string)
  default     = {}
  sensitive   = true
}
