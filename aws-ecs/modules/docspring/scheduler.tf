# The scheduled tasks in reference/deployment.yml (hourly, daily and weekly rake buckets), started by EventBridge
# Scheduler on Fargate. The image decides what each bucket runs, and a run still going when the next starts makes the
# next one exit, so a late or doubled start does no harm.

resource "aws_scheduler_schedule_group" "this" {
  name = var.name
  tags = local.tags
}

resource "aws_scheduler_schedule" "task" {
  for_each = local.scheduled_tasks

  name                         = local.task_names[each.key]
  group_name                   = aws_scheduler_schedule_group.this.name
  schedule_expression          = each.value.cron
  schedule_expression_timezone = "UTC"
  state                        = "ENABLED"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_ecs_cluster.this.arn
    role_arn = aws_iam_role.scheduler.arn

    ecs_parameters {
      task_definition_arn     = aws_ecs_task_definition.task[each.key].arn
      task_count              = 1
      launch_type             = "FARGATE"
      platform_version        = "LATEST"
      enable_ecs_managed_tags = true
      propagate_tags          = "TASK_DEFINITION"

      network_configuration {
        subnets          = local.private_subnet_ids
        security_groups  = [aws_security_group.app.id]
        assign_public_ip = false
      }
    }

    # Retries only cover RunTask failing to start the task (such as Fargate capacity), not the task's own exit code.
    # Give up after 15 minutes so a retried hourly run can't drift into the next one.
    retry_policy {
      maximum_retry_attempts       = 2
      maximum_event_age_in_seconds = 900
    }
  }

  lifecycle {
    # scripts/deploy moves the schedule to the new revision after the release command succeeds
    ignore_changes = [target[0].ecs_parameters[0].task_definition_arn]
  }

  depends_on = [aws_iam_role_policy.scheduler]
}
