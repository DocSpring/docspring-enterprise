data "aws_region" "current" {}
data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  region     = data.aws_region.current.region
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition

  tags = merge({ "docspring:install" = var.name }, var.tags)

  # What each task runs, from reference/deployment.yml at the root of this repository. Keep these in step with it:
  # services, release_command and scheduled_tasks. The keys are also the task definition families and service names
  # ("<name>-<key>", with underscores as dashes).
  services = {
    web       = ["run_as_deploy", "puma", "-C", "config/puma.rb"]
    worker    = ["run_as_deploy", "sidekiq"]
    worker_gj = ["run_as_deploy", "good_job"]
  }
  release_command = ["run_as_deploy", "rake", "db:prepare"]
  scheduled_tasks = {
    # AWS cron: minutes hours day-of-month month day-of-week year, in UTC (schedule_expression_timezone)
    hourly = { command = ["run_as_deploy", "rake", "timers:hourly"], cron = "cron(15 * * * ? *)" }  # 15 * * * *
    daily  = { command = ["run_as_deploy", "rake", "timers:daily"], cron = "cron(0 3 * * ? *)" }    # 0 3 * * *
    weekly = { command = ["run_as_deploy", "rake", "timers:weekly"], cron = "cron(0 4 ? * SUN *)" } # 0 4 * * 0
  }

  # Fargate sizes. The contract's recommendations rounded up to sizes Fargate offers: web asks for 1 vCPU and 1536Mi,
  # and 1 vCPU starts at 2 GiB.
  default_task_sizes = {
    web       = { cpu = 1024, memory = 2048 }
    worker    = { cpu = 1024, memory = 3072 }
    worker_gj = { cpu = 512, memory = 1024 }
    release   = { cpu = 1024, memory = 2048 }
    hourly    = { cpu = 1024, memory = 2048 }
    daily     = { cpu = 1024, memory = 2048 }
    weekly    = { cpu = 1024, memory = 2048 }
  }
  task_sizes = merge(local.default_task_sizes, var.task_sizes)

  # Every task definition: the services, the release command and the scheduled tasks
  tasks = merge(
    { for k, command in local.services : k => { command = command } },
    { release = { command = local.release_command } },
    { for k, t in local.scheduled_tasks : k => { command = t.command } },
  )
  task_names = { for k in keys(local.tasks) : k => "${var.name}-${replace(k, "_", "-")}" }

  web_port = 4001
}
