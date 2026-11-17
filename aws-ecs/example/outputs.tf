output "url" {
  value = module.docspring.url
}

output "alb_dns_name" {
  value = module.docspring.alb_dns_name
}

output "alb_zone_id" {
  value = module.docspring.alb_zone_id
}

output "cluster_name" {
  value = module.docspring.cluster_name
}

output "service_names" {
  value = module.docspring.service_names
}

output "log_groups" {
  value = module.docspring.log_groups
}

output "deploy_command" {
  value = module.docspring.deploy_command
}

output "run_task_command" {
  value = module.docspring.run_task_command
}

output "ecs_exec_command" {
  value = module.docspring.ecs_exec_command
}

output "nat_public_ips" {
  value = module.docspring.nat_public_ips
}

output "app_secret_arn" {
  value = module.docspring.app_secret_arn
}
