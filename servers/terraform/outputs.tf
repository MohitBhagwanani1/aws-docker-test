output "alb_dns_name" {
  description = "ALB DNS name for accessing services"
  value       = aws_lb.alb.dns_name
}

output "alb_url_service1" {
  description = "URL for Service 1 via ALB"
  value       = "http://${aws_lb.alb.dns_name}/service1"
}

output "alb_url_service2" {
  description = "URL for Service 2 via ALB"
  value       = "http://${aws_lb.alb.dns_name}/service2"
}

output "asg_name" {
  description = "Auto Scaling Group name"
  value       = aws_autoscaling_group.devops_asg.name
}

output "target_group_service1_arn" {
  description = "Target Group ARN for Service 1"
  value       = aws_lb_target_group.service1.arn
}

output "target_group_service2_arn" {
  description = "Target Group ARN for Service 2"
  value       = aws_lb_target_group.service2.arn
}
