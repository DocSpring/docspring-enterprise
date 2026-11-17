# DocSpring Enterprise on AWS ECS (Fargate)

A Terraform module that runs DocSpring Enterprise in your own AWS account on ECS Fargate, with everything it needs:

- a VPC with public and private subnets in 2 or 3 availability zones and a NAT gateway (or your existing VPC);
- RDS PostgreSQL 17 (encrypted, 7 days of point-in-time backups, deletion protection, optional Multi-AZ);
- ElastiCache Valkey (Redis compatible) with TLS and an auth token;
- a private, versioned, encrypted S3 bucket for uploaded and generated files;
- an Application Load Balancer with HTTPS (your ACM certificate, or one the module creates in your Route 53 zone);
- the `web`, `worker` and `worker_gj` services on Fargate (Graviton by default), with CPU autoscaling for web and
  worker and a deployment circuit breaker that rolls back a failed rollout;
- the release command and the hourly, daily and weekly scheduled tasks (EventBridge Scheduler);
- the app's secrets in Secrets Manager, and least-privilege IAM roles.

`modules/docspring/` is the module. `example/` is a root module that calls it: copy it to start your own.
`scripts/deploy` puts a release live. What every DocSpring deployment runs is in
[`reference/deployment.yml`](../reference/deployment.yml).

## Prerequisites

- Terraform 1.6 or later, or OpenTofu 1.6 or later.
- The AWS CLI v2, and the [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html)
  if you want a shell or Rails console in a running task (ECS Exec).
- Bash, for `scripts/deploy` (macOS's built-in bash 3.2 works).
- From DocSpring: your license key and the Docker Hub username and access token for the private image
  `docspringcom/docspring-enterprise`.
- A host name for DocSpring, such as `docspring.example.com`, and either a Route 53 hosted zone for it (the module
  then creates the certificate and DNS record) or an ACM certificate for it in the region you install in.
- An email provider (SMTP, Postmark, SendGrid, Mailgun or Amazon SES) for invitations and password resets:
  [Email notifications](https://docspring.com/docs/enterprise/configuration/email-notifications/).

### AWS credentials

Sign in with an AWS CLI profile backed by IAM Identity Center (SSO) or an assumed role, never IAM user access keys:

```sh
aws configure sso --profile docspring-admin   # once
aws sso login --profile docspring-admin
```

Set `aws_profile = "docspring-admin"` in `terraform.tfvars` (or `export AWS_PROFILE=docspring-admin`), and use the
same profile for `scripts/deploy`. The person or pipeline that runs Terraform needs to create everything listed
above; the deploy script needs `ecs:RunTask`, `ecs:DescribeTasks`, `ecs:DescribeTaskDefinition`,
`ecs:DescribeServices`, `ecs:UpdateService`, `scheduler:GetSchedule`, `scheduler:UpdateSchedule`, `logs:GetLogEvents`
and `iam:PassRole` on the module's task, execution and scheduler roles.

## Install

1. Copy `example/` somewhere you keep infrastructure code, and in it copy `terraform.tfvars.example` to
   `terraform.tfvars` and fill it in. It holds secrets: keep it out of version control (or pass the secret values as
   `TF_VAR_license_key`, `TF_VAR_registry_password` and `TF_VAR_admin_password`). Settings that aren't in the example
   (task sizes, counts, the database and Redis sizes, an existing VPC) are the module's variables in
   `modules/docspring/variables.tf`: pass them in `main.tf`.
2. Store the state remotely. The Terraform state contains the generated secrets (the database password, the Redis
   token, `SECRET_KEY_BASE` and the submission data encryption key), so keep it in an encrypted S3 bucket only your
   administrators can read: uncomment the `backend "s3"` block in `main.tf`.
3. Apply:

   ```sh
   terraform init
   terraform apply
   ```

   This takes about 15 to 20 minutes, most of it RDS and ElastiCache. The services start, but they can't serve
   anything until the database has its schema.

4. Run the deploy command that `terraform output deploy_command` prints, from the `aws-ecs` folder:

   ```sh
   ./scripts/deploy --region us-east-1 --cluster docspring --name docspring
   ```

   It runs the release command (`rake db:prepare`), which loads the schema and creates the admin user, then
   restarts the services and waits until they're healthy.

5. If you didn't give the module a Route 53 zone, point your host name at `terraform output alb_dns_name` (a CNAME, or
   an alias record with `alb_zone_id`).

6. Back up the submission data encryption key somewhere outside AWS, such as your password manager. It encrypts the
   data DocSpring stores, and losing it makes that data unreadable:

   ```sh
   aws secretsmanager get-secret-value --secret-id "$(terraform output -raw app_secret_arn)" \
     --query SecretString --output text | python3 -c 'import json,sys; print(json.load(sys.stdin)["DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY"])'
   ```

### First sign-in

Open `https://docspring.example.com` and sign in with `admin_email` and `admin_password`. Change the password straight
away (the value in Terraform is only used to create the user on an empty database). The admin dashboard is at
`/admin`.

## Settings

- Settings that aren't secret go in `extra_environment`, secret ones (an email provider's token, an SMTP password) in
  `extra_secrets`. Every setting:
  [Environment variables](https://docspring.com/docs/enterprise/configuration/environment-variables/).
- The module sets `DOCSPRING_DOMAIN_NAME`, `DOCSPRING_FORCE_SSL=true` (the load balancer terminates TLS), the S3
  bucket and region, and `PORT=4001` on web. The app uses the task role for S3: there are no access keys.
- After changing settings, run `terraform apply` and then the deploy command: new settings only reach tasks that
  start after the change.

## Upgrade

1. Pick a release from [docspring.com/enterprise-releases](https://docspring.com/enterprise-releases) and read its
   notes.
2. Set `image_tag` to it in `terraform.tfvars` and run `terraform apply`. This registers new task definitions and
   changes nothing that's running: the services and schedules ignore task definition changes.
3. Run the deploy command. It runs the release command (database migrations) on the new release, and only if it
   succeeds moves the services to the new release, waits until every rollout has finished, and then moves the
   scheduled tasks.

Why two steps: Terraform has no way to run a one-off task and wait for it before updating a service, short of a
local command in Terraform, which breaks in CI runners and Terraform Cloud. If the services followed Terraform
directly, `terraform apply` would start the new code before its migrations ran. With the deploy script, new code
never runs against a database that hasn't been migrated for it, and a failed migration leaves everything on the old
release (`terraform plan` still shows nothing to change for the services afterwards). If you forget step 3, nothing
moves: the old release keeps running.

If a rollout fails, ECS rolls that service back to its previous task definition and the script stops with the
reason. The migrations have already run; the previous release works with them. To go back to an earlier release, set
`image_tag` back, apply and deploy again (migrations aren't reversed).

`scripts/deploy` always starts new tasks, even when nothing changed. That's also how to make running tasks pick up a
changed secret.

### Image pulls

Fargate doesn't cache images, so every task that starts pulls the whole image from Docker Hub, through the NAT
gateway: each service task, each deploy and each scheduled task run (the hourly one alone is about 730 pulls a
month). The image is large (it includes Chromium, LibreOffice and the field detection model), so that's NAT data
charges and Docker Hub pulls. To cut both, copy the image to Amazon ECR with an
[ECR pull-through cache rule](https://docs.aws.amazon.com/AmazonECR/latest/userguide/pull-through-cache.html) for
Docker Hub (with the Docker Hub credentials in a Secrets Manager secret whose name starts with `ecr-pullthroughcache/`),
add VPC interface endpoints for `ecr.api` and `ecr.dkr`, and set `image_repository` to the cache's repository, such
as `123456789012.dkr.ecr.us-east-1.amazonaws.com/docker-hub/docspringcom/docspring-enterprise`, with
`registry_username = null`. The module then grants the execution role ECR pull permissions; the pull-through cache
also needs `ecr:CreateRepository` and `ecr:BatchImportUpstreamImage` the first time it pulls a tag. This module
doesn't build the cache.

## One-off commands

- A task that runs a command and exits, such as a rake task: `terraform output run_task_command` prints an
  `aws ecs run-task` command (with `rake about` as the example: change the command in `--overrides`). Every command
  starts with `run_as_deploy`. Its logs are in the release log group (`terraform output log_groups`).
- A shell or Rails console in a running web task (ECS Exec, on by default): `terraform output ecs_exec_command`.
  In the shell, run `run_as_deploy bin/rails console`. The shell itself runs as root with the container's few
  capabilities, so run the app's commands through `run_as_deploy`. Who can do this is controlled by the
  `ecs:ExecuteCommand` IAM permission; turn it off with `enable_ecs_exec = false` (then apply and deploy).

## Container security on Fargate

`reference/deployment.yml` asks for containers that start as root with every Linux capability dropped and only
`SETUID`, `SETGID` and `KILL` added, plus `NET_ADMIN` where the platform allows it: `run_as_deploy` uses `NET_ADMIN`
to block the cloud metadata address (169.254.169.254) with iptables, then switches to the unprivileged `deploy` user. Fargate only lets a task add one
capability, `SYS_PTRACE`. So this module drops every capability in the default set except `SETUID` and `SETGID` (to
switch users) and `KILL` (so the stop signal reaches the app, which then shuts down cleanly). Once the app runs as `deploy` it has no capabilities.

Without `NET_ADMIN`, `run_as_deploy` logs `Skipping iptables configuration` at startup and carries on. That costs
nothing on Fargate: the EC2 instance metadata service isn't reachable from a Fargate task, so there's no instance
role to protect. A task's own credentials come from the ECS credentials endpoint (169.254.170.2), and the task role
can only read and write the uploads bucket.

If your policies require the firewall rule itself, run the tasks on ECS with EC2 container instances instead of
Fargate, where `NET_ADMIN` can be added. There, also set `ECS_AWSVPC_BLOCK_IMDS=true` in the ECS agent's config and an
IMDS hop limit of 1 on the instances, so tasks can't reach the instance role. This module doesn't build that option.

Other settings: the containers aren't privileged, the root file system is writable (the app needs it), and Fargate
applies the container runtime's default seccomp profile. ECS has no equivalent of `allowPrivilegeEscalation: false`
on Fargate.

## Costs

Rough monthly costs for the defaults in us-east-1, at on-demand prices in late 2026. Check the
[AWS Pricing Calculator](https://calculator.aws/) for your region and usage.

| Component | Defaults | About |
| --- | --- | --- |
| Fargate, web | 2 tasks, 1 vCPU and 2 GB each, ARM64 | $58 |
| Fargate, worker | 2 tasks, 1 vCPU and 3 GB each | $63 |
| Fargate, worker_gj | 1 task, 0.5 vCPU and 1 GB | $14 |
| Fargate, scheduled tasks | a few minutes an hour, 1 vCPU and 2 GB | $2 to $5 |
| RDS PostgreSQL | db.t4g.medium, single-AZ, 50 GB gp3 | $53 |
| ElastiCache Valkey | cache.t4g.small, one node | $19 |
| NAT gateway | one, plus $0.045 per GB through it (image pulls) | $33 plus data |
| Application Load Balancer | plus load balancer capacity units | $22 |
| Public IPv4 addresses | load balancer (one per AZ) and NAT gateway | $11 |
| CloudWatch Logs, Secrets Manager, S3 | depends on volume | $5 to $20 |
| **Total** | | **about $280 to $300, plus data** |

Changes from the defaults: X86_64 adds about 25% to Fargate. Multi-AZ doubles the database (`db_multi_az`, about
+$53) or Redis (`redis_multi_az`, about +$19). One NAT gateway per AZ adds about $33 each. Autoscaling adds tasks
under load, up to `web_max_count` and `worker_max_count`. Container Insights adds CloudWatch charges.

## Destroy

The database and load balancer have deletion protection, the database takes a final snapshot, and S3 won't delete a
bucket that has files in it. To remove an install:

1. Set `deletion_protection = false`, run `terraform apply`.
2. Empty the uploads bucket, including old versions (in the S3 console, "Empty").
3. Run `terraform destroy`.

What's left behind: the database's final snapshot (`<name>-final`, delete it when you no longer need it), the
Secrets Manager secrets for 30 days (restorable until then), and the old task definition revisions (inactive, free).
The final snapshot needs the submission data encryption key to be useful: keep your copy of it as long as you keep
the snapshot.

## Rotating the generated secrets

- Database password: `terraform apply -replace=module.docspring.random_password.db`, then the deploy command. RDS
  changes the password during the apply, so new database connections fail until the deploy command has restarted
  the tasks: do it in a quiet period.
- Redis token: `terraform apply -replace=module.docspring.random_password.redis`, then the deploy command (ElastiCache
  accepts both tokens during the rotation).
- `SECRET_KEY_BASE`: `terraform apply -replace=module.docspring.random_id.secret_key_base`, then deploy. Everyone is
  signed out.
- Never replace the submission data encryption key: data encrypted with it can't be read with a new one.

## Moving an existing install here

Set `secret_key_base` and `submission_data_encryption_key` to the values your current install uses, restore its
database into the new RDS instance and copy its files into the new bucket before the first deploy. Ask DocSpring
support for help with the move.
