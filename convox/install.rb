#!/usr/bin/env ruby
# frozen_string_literal: true

# Installs DocSpring Enterprise on a Convox rack in your AWS account: the rack, an S3 bucket, an RDS PostgreSQL
# database and an ElastiCache Redis cluster, then the DocSpring app. Run it again to resume after a failure; finished
# steps are skipped.
#
#   AWS_PROFILE=docspring ./install.rb          # install, asking for anything missing
#   AWS_PROFILE=docspring ./install.rb plan     # what would change, without changing anything
#   AWS_PROFILE=docspring ./install.rb status   # what exists
#   ./install.rb --help                         # every option and setting
#
# Non-interactive (CI and coding agents): add --yes --json and pass every setting as a flag or environment variable.
# The settings are saved to .installer_config.json, which holds generated passwords: keep it safe.

if ENV['CONVOX_INSTALLER_PATH']
  # A local checkout of the convox_installer gem, for developing the gem
  $LOAD_PATH.unshift File.join(ENV.fetch('CONVOX_INSTALLER_PATH'), 'lib')
else
  require 'bundler/inline'

  gemfile do
    source 'https://rubygems.org'
    gem 'convox_installer', '~> 4.0'
  end
end

require 'convox_installer'
require 'fileutils'
require 'securerandom'
include ConvoxInstaller

Dir.chdir(__dir__)

S3_BUCKET_CORS_RULE = <<~TERRAFORM
  cors_rule {
    allowed_headers = ["Authorization", "cache-control", "x-requested-with"]
    allowed_methods = ["PUT", "POST", "GET"]
    allowed_origins = ["*"]
    expose_headers  = []
    max_age_seconds = 3000
  }
TERRAFORM

# The nodes must fit a worker (3 GB of memory, convox.example.yml) beside the rack's own pods; a t3.medium (4 GB) can't
# hold one. The rack adds nodes as the services need them.
@prompts = ConvoxInstaller::Config::DEFAULT_PROMPTS.reject { |p| p[:key] == :stack_name }.map do |p|
  p[:key] == :instance_type ? p.merge(default: 't3.large') : p
end + [
  {
    key: :stack_name,
    title: 'Convox Rack Name',
    prompt: 'Please enter a name for your Convox rack',
    default: 'docspring-enterprise'
  },
  {
    section: 'DocSpring Enterprise',
    info: "We email you your license key and the credentials for our Docker registry.\n" \
          'If you don\'t have them, contact support@docspring.com.'
  },
  {
    key: :docker_registry_url,
    title: 'Docker Registry URL',
    value: '691950705664.dkr.ecr.us-east-1.amazonaws.com'
  },
  {
    key: :docker_registry_username,
    title: 'Docker Registry Username (Access Key ID)'
  },
  {
    key: :docker_registry_password,
    title: 'Docker Registry Password (Secret Access Key)'
  },
  {
    key: :docspring_license,
    title: 'DocSpring License'
  },
  {
    key: :admin_email,
    title: 'Admin User Email',
    prompt: 'Please enter the email address for the first admin user',
    default: 'admin@example.com',
    validate: /\A[^@\s]+@[^@\s]+\z/
  },
  {
    key: :convox_app_name,
    title: 'Convox App Name',
    value: 'docspring'
  },
  {
    key: :admin_password,
    title: 'Admin User Password',
    value: -> { SecureRandom.hex(12) }
  },
  {
    key: :s3_bucket_name,
    title: 'S3 Bucket for templates and PDFs',
    value: -> { "docspring-docs-#{SecureRandom.hex(4)}" }
  },
  {
    key: :s3_bucket_cors_rule,
    value: S3_BUCKET_CORS_RULE,
    hidden: true
  },
  {
    key: :secret_key_base,
    value: -> { SecureRandom.hex(64) },
    hidden: true
  },
  {
    key: :data_encryption_key,
    value: -> { SecureRandom.hex(32) },
    hidden: true
  },
  {
    key: :database_username,
    value: 'docspring',
    hidden: true
  }
]

ensure_requirements!
settings = prompt_for_config

# Your copy of the app's configuration, which you edit (the image version, a domain) and deploy with ./update.sh
FileUtils.cp('convox.example.yml', 'convox.yml') unless dry_run? || File.exist?('convox.yml')

backup_convox_host_and_rack
install_convox
validate_convox_rack_and_write_current!
validate_convox_rack_api!

# update.sh and the docs' commands read the rack's name from this file
File.write('.rack_name', settings.fetch(:stack_name)) unless dry_run?

create_convox_app!
set_default_app_for_directory!
add_docker_registry!

add_s3_bucket
add_rds_database
add_elasticache_cluster
apply_terraform_update!

domain = default_service_domain_name
result_output(:domain, domain)

app_exists = !dry_run? || convox_api_get('/apps').any? { |app| app['name'] == settings.fetch(:convox_app_name) }
current_env = app_exists ? convox_env_vars : {}

env = {
  'DATABASE_URL' => rds_details[:postgres_url],
  'REDIS_URL' => elasticache_details[:redis_url],
  'DOCSPRING_AWS_ACCESS_KEY_ID' => s3_bucket_details[:access_key_id],
  'DOCSPRING_AWS_ACCESS_KEY_SECRET' => s3_bucket_details[:secret_access_key],
  'DOCSPRING_AWS_UPLOADS_S3_BUCKET' => s3_bucket_details[:name],
  'DOCSPRING_AWS_UPLOADS_S3_REGION' => settings.fetch(:aws_region),
  'SECRET_KEY_BASE' => settings.fetch(:secret_key_base),
  'DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY' => settings.fetch(:data_encryption_key),
  'DOCSPRING_ADMIN_EMAIL' => settings.fetch(:admin_email),
  'DOCSPRING_ADMIN_PASSWORD' => settings.fetch(:admin_password),
  'DOCSPRING_LICENSE' => settings.fetch(:docspring_license)
}
# Set once, so a custom domain or email provider set up later isn't changed back when this script runs again.
# Emails stay off until you configure an email provider.
env['DOCSPRING_DOMAIN_NAME'] = domain unless current_env.key?('DOCSPRING_DOMAIN_NAME')
env['DOCSPRING_DISABLE_EMAILS'] = 'true' unless current_env.key?('DOCSPRING_DISABLE_EMAILS')
set_convox_env!(env)

# The same steps as update.sh: build a release, run its release command (which creates the database schema and the
# first admin user), then start the services on it
step 'initial_deploy', 'Deploy DocSpring Enterprise for the first time',
     check: -> { convox_processes.any? { |process| process['name'] == 'web' } } do
  release_id = capture_convox_command!('build --id').to_s.strip
  raise ConvoxInstaller::StepFailed, 'convox build --id printed no release ID' if release_id.empty?

  run_convox_command! ['run', 'command', 'run_as_deploy rake db:prepare', '--release', release_id]
  run_convox_command! ['releases', 'promote', release_id, '--wait']
end

step 'health_check', 'Check PostgreSQL, Redis, S3, background jobs and PDF generation',
     check: -> { config[:health_check_passed] == 'true' } do
  run_convox_command! ['run', 'command', 'run_as_deploy rake checks:health_check checks:generate_test_submission']
  config[:health_check_passed] = 'true'
end

return if dry_run?

rds_identifier = "#{settings.fetch(:stack_name)}-rds-#{settings.fetch(:random_id)}"

puts
logger.info 'All done!'
puts
puts "Open https://#{domain} and sign in as #{settings.fetch(:admin_email)}, then change the password."
puts "The first password is admin_password in #{File.join(__dir__, '.installer_config.json')}:"
puts
puts '    ruby -rjson -e \'puts JSON.parse(File.read(".installer_config.json"))["config"]["admin_password"]\''
puts
puts 'Keep a copy of data_encryption_key from that file somewhere outside AWS, such as your password manager.'
puts 'Without it, the data DocSpring stores can\'t be read.'
puts
puts 'Next:'
puts '  * Set up your domain and an email provider: https://docspring.com/docs/enterprise/aws-convox/custom-domain/'
puts '  * Upgrade DocSpring: change the image tag in convox.yml, then run ./update.sh'
puts '  * Documentation: https://docspring.com/docs/enterprise/'
puts
puts 'To remove everything from your AWS account, in this order:'
puts
puts " 1) Turn off the database's deletion protection:"
puts "    aws rds modify-db-instance --db-instance-identifier #{rds_identifier} \\"
puts '      --no-deletion-protection --apply-immediately'
puts " 2) Empty the #{s3_bucket_details[:name]} bucket, including old versions (the S3 console's Empty button)."
puts " 3) Delete the app: convox apps delete #{settings.fetch(:convox_app_name)}"
puts " 4) Uninstall the rack and its AWS resources: convox rack uninstall #{settings.fetch(:stack_name)}"
puts " 5) Delete what the uninstall keeps: the database's final snapshot (#{rds_identifier}-final-snapshot) once you"
puts "    no longer need it, and the log groups /convox/#{settings.fetch(:stack_name)}/#{settings.fetch(:convox_app_name)} " \
     "and /convox/#{settings.fetch(:stack_name)}/system."
puts
puts 'Contact support@docspring.com if you need any help.'
