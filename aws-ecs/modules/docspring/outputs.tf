output "url" {
  description = "DocSpring's address."
  value       = "https://${var.domain_name}"
}

output "alb_dns_name" {
  description = "The load balancer's DNS name. Without route53_zone_id, point domain_name at it (a CNAME or an alias record)."
  value       = aws_lb.this.dns_name
}

output "alb_zone_id" {
  description = "The load balancer's hosted zone ID, for an alias record in a zone this module doesn't manage."
  value       = aws_lb.this.zone_id
}

output "region" {
  description = "The AWS region."
  value       = local.region
}

output "cluster_name" {
  description = "The ECS cluster."
  value       = aws_ecs_cluster.this.name
}

output "service_names" {
  description = "The ECS services."
  value = {
    web       = aws_ecs_service.autoscaled["web"].name
    worker    = aws_ecs_service.autoscaled["worker"].name
    worker_gj = aws_ecs_service.worker_gj.name
  }
}

output "task_definition_families" {
  description = "The task definition family of each service, the release command and each scheduled task."
  value       = local.task_names
}

output "log_groups" {
  description = "The CloudWatch log group of each task definition family."
  value       = { for k, g in aws_cloudwatch_log_group.task : k => g.name }
}

output "deploy_command" {
  description = "Run this from the aws-ecs folder after every terraform apply: it runs the release command, then puts the new task definitions live."
  value       = "./scripts/deploy --region ${local.region} --cluster ${aws_ecs_cluster.this.name} --name ${var.name}"
}

output "run_task_command" {
  description = "Runs a one-off command (here `rake about`) as a task with the release task definition. Follow its logs in the release log group."
  value = join(" ", [
    "aws ecs run-task --region ${local.region} --cluster ${aws_ecs_cluster.this.name}",
    "--task-definition ${local.task_names["release"]} --launch-type FARGATE",
    "--network-configuration '${jsonencode({ awsvpcConfiguration = { subnets = local.private_subnet_ids, securityGroups = [aws_security_group.app.id], assignPublicIp = "DISABLED" } })}'",
    "--overrides '{\"containerOverrides\":[{\"name\":\"app\",\"command\":[\"run_as_deploy\",\"rake\",\"about\"]}]}'",
  ])
}

output "ecs_exec_command" {
  description = "Opens a shell in a running web task (needs enable_ecs_exec and the Session Manager plugin for the AWS CLI). In the shell, `run_as_deploy bin/rails console` starts a Rails console as the deploy user."
  value = var.enable_ecs_exec ? join(" ", [
    "aws ecs execute-command --region ${local.region} --cluster ${aws_ecs_cluster.this.name} --container app --interactive --command /bin/bash",
    "--task \"$(aws ecs list-tasks --region ${local.region} --cluster ${aws_ecs_cluster.this.name} --service-name ${aws_ecs_service.autoscaled["web"].name} --query 'taskArns[0]' --output text)\"",
  ]) : "ECS Exec is off: set enable_ecs_exec = true, apply and run the deploy command (tasks started before keep it off)."
}

output "uploads_bucket" {
  description = "The S3 bucket for uploaded and generated files."
  value       = aws_s3_bucket.uploads.id
}

output "database_endpoint" {
  description = "The PostgreSQL host and port."
  value       = aws_db_instance.this.endpoint
}

output "redis_endpoint" {
  description = "The Valkey primary endpoint."
  value       = aws_elasticache_replication_group.this.primary_endpoint_address
}

output "app_secret_arn" {
  description = "The Secrets Manager secret with the app's secret settings (a JSON object)."
  value       = aws_secretsmanager_secret.app.arn
}

output "nat_public_ips" {
  description = "The public addresses the tasks' outbound traffic comes from (when the module created the VPC), for allowlists such as your SMTP server's."
  value       = aws_eip.nat[*].public_ip
}
