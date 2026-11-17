# The cluster, a task definition for each service, the release command and each scheduled task, and the services.
#
# Terraform registers task definitions; scripts/deploy puts them live. The services ignore changes to their task
# definition, so `terraform apply` with a new image_tag (or new settings) registers new revisions and changes nothing
# that's running. scripts/deploy then runs the release command (database migrations) on the new revision, and only if
# it succeeds moves the services and the schedules to their new revisions. New code never runs against a database
# that hasn't been migrated for it, and a failed migration leaves everything on the old release. README.md, "Upgrade".

# Container Insights is off by default because it adds CloudWatch charges; container_insights turns it on.
#trivy:ignore:AVD-AWS-0034
resource "aws_ecs_cluster" "this" {
  name = var.name

  setting {
    name  = "containerInsights"
    value = var.container_insights
  }

  tags = local.tags
}

# CloudWatch Logs' own encryption. A customer managed KMS key would add cost and a key policy to maintain.
#trivy:ignore:AVD-AWS-0017
resource "aws_cloudwatch_log_group" "task" {
  for_each          = local.task_names
  name              = "/ecs/${var.name}/${replace(each.key, "_", "-")}"
  retention_in_days = var.log_retention_days
  tags              = local.tags
}

locals {
  image = "${var.image_repository}:${var.image_tag}"

  # Settings every task gets. The secrets come from Secrets Manager (secrets.tf).
  base_environment = merge({
    DOCSPRING_DOMAIN_NAME           = var.domain_name
    DOCSPRING_FORCE_SSL             = "true" # the load balancer terminates TLS
    DOCSPRING_ADMIN_EMAIL           = var.admin_email
    DOCSPRING_AWS_UPLOADS_S3_BUCKET = aws_s3_bucket.uploads.id
    DOCSPRING_AWS_UPLOADS_S3_REGION = local.region
  }, var.extra_environment)

  # The container settings in reference/deployment.yml are: drop ALL capabilities, add SETUID, SETGID and KILL, and
  # NET_ADMIN where the platform allows it.
  # Fargate can't add capabilities (only SYS_PTRACE), so dropping ALL would also drop SETUID and SETGID, and
  # run_as_deploy couldn't switch to the deploy user. Instead this drops every capability in the container runtime's
  # default set except:
  # - SETUID and SETGID, which gosu needs to switch to the deploy user;
  # - KILL, so the stop signal (SIGTERM) reaches the app and Sidekiq and Puma shut down cleanly.
  # NET_ADMIN can't be added, so run_as_deploy logs a warning and skips its firewall rule for 169.254.169.254. On
  # Fargate that address (the EC2 instance metadata service) isn't reachable from a task anyway: there's no instance
  # role to steal. Once the app runs as deploy it has no capabilities at all.
  dropped_capabilities = [
    "AUDIT_WRITE", "CHOWN", "DAC_OVERRIDE", "FOWNER", "FSETID", "MKNOD", "NET_BIND_SERVICE", "NET_RAW", "SETFCAP",
    "SETPCAP", "SYS_CHROOT",
  ]

  container_definitions = {
    for k, t in local.tasks : k => [merge(
      {
        name      = "app"
        image     = local.image
        essential = true
        command   = t.command

        environment = [
          for name, value in merge(local.base_environment, k == "web" ? { PORT = tostring(local.web_port) } : {}) :
          { name = name, value = value }
        ]
        secrets = [
          for name in local.app_secret_names :
          { name = name, valueFrom = "${aws_secretsmanager_secret.app.arn}:${name}::" }
        ]

        portMappings = k == "web" ? [{ containerPort = local.web_port, protocol = "tcp", name = "http" }] : []

        # Starts as root so run_as_deploy can switch to deploy: no `user`, not privileged
        privileged             = false
        readonlyRootFilesystem = false
        linuxParameters = {
          capabilities       = { add = [], drop = local.dropped_capabilities }
          initProcessEnabled = true # reaps ECS Exec's processes
        }

        # Fargate's maximum: time for Sidekiq to finish its jobs and Puma its requests after SIGTERM
        stopTimeout = 120

        logConfiguration = {
          logDriver = "awslogs"
          options = {
            awslogs-group         = aws_cloudwatch_log_group.task[k].name
            awslogs-region        = local.region
            awslogs-stream-prefix = replace(k, "_", "-")
            mode                  = "non-blocking"
            max-buffer-size       = "25m"
          }
        }
      },
      local.use_registry_credentials ? {
        repositoryCredentials = { credentialsParameter = aws_secretsmanager_secret.registry[0].arn }
      } : {},
    )]
  }
}

resource "aws_ecs_task_definition" "task" {
  for_each = local.tasks

  family                   = local.task_names[each.key]
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = tostring(local.task_sizes[each.key].cpu)
  memory                   = tostring(local.task_sizes[each.key].memory)
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn
  container_definitions    = jsonencode(local.container_definitions[each.key])

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = var.cpu_architecture
  }

  # Keep old revisions registered when Terraform registers new ones: the services keep running theirs until
  # scripts/deploy moves them, and the circuit breaker rolls back to them.
  skip_destroy = true

  tags = local.tags
}

# --- Services -------------------------------------------------------------------------------------------------------

locals {
  autoscaled_services = {
    web    = { min = var.web_min_count, max = var.web_max_count, cpu_target = var.web_cpu_target }
    worker = { min = var.worker_min_count, max = var.worker_max_count, cpu_target = var.worker_cpu_target }
  }
}

resource "aws_ecs_service" "autoscaled" {
  for_each = local.autoscaled_services

  name            = local.task_names[each.key]
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.task[each.key].arn
  desired_count   = each.value.min

  launch_type      = "FARGATE"
  platform_version = "LATEST"

  network_configuration {
    subnets          = local.private_subnet_ids
    security_groups  = [aws_security_group.app.id]
    assign_public_ip = false
  }

  dynamic "load_balancer" {
    for_each = each.key == "web" ? [1] : []

    content {
      target_group_arn = aws_lb_target_group.web.arn
      container_name   = "app"
      container_port   = local.web_port
    }
  }

  # Rails takes a while to boot on a cold task
  health_check_grace_period_seconds = each.key == "web" ? 180 : null

  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  enable_execute_command  = var.enable_ecs_exec
  enable_ecs_managed_tags = true
  propagate_tags          = "SERVICE"

  tags = local.tags

  lifecycle {
    # scripts/deploy moves the service to new task definition revisions; autoscaling sets the count
    ignore_changes = [task_definition, desired_count]
  }

  depends_on = [aws_lb_listener.https, aws_iam_role_policy.execution]
}

resource "aws_ecs_service" "worker_gj" {
  name            = local.task_names["worker_gj"]
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.task["worker_gj"].arn
  desired_count   = var.worker_gj_count

  launch_type      = "FARGATE"
  platform_version = "LATEST"

  network_configuration {
    subnets          = local.private_subnet_ids
    security_groups  = [aws_security_group.app.id]
    assign_public_ip = false
  }

  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  enable_execute_command  = var.enable_ecs_exec
  enable_ecs_managed_tags = true
  propagate_tags          = "SERVICE"

  tags = local.tags

  lifecycle {
    # scripts/deploy moves the service to new task definition revisions
    ignore_changes = [task_definition]
  }

  depends_on = [aws_iam_role_policy.execution]
}

# --- Autoscaling (web and worker, on CPU) ---------------------------------------------------------------------------

resource "aws_appautoscaling_target" "service" {
  for_each = local.autoscaled_services

  service_namespace  = "ecs"
  resource_id        = "service/${aws_ecs_cluster.this.name}/${aws_ecs_service.autoscaled[each.key].name}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = each.value.min
  max_capacity       = each.value.max

  tags = local.tags
}

resource "aws_appautoscaling_policy" "cpu" {
  for_each = local.autoscaled_services

  name               = "${local.task_names[each.key]}-cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.service[each.key].service_namespace
  resource_id        = aws_appautoscaling_target.service[each.key].resource_id
  scalable_dimension = aws_appautoscaling_target.service[each.key].scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value       = each.value.cpu_target
    scale_out_cooldown = 60
    scale_in_cooldown  = 300

    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}
