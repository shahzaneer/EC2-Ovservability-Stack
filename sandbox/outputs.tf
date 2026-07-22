# =============================================================================
# EC2 ALERTS -- SANDBOX OUTPUTS
# =============================================================================

output "excluded_eks_node_ids" {
  description = "Instance IDs that were excluded because they belong to EKS managed node groups"
  value       = local.excluded_eks_node_ids
}

output "sns_topic_arn" {
  description = "ARN of the centralized EC2 alerts SNS topic"
  value       = module.ec2_alerts.sns_topic_arn
}

output "chatbot_configuration_arn" {
  description = "ARN of the AWS Chatbot Slack channel configuration"
  value       = module.ec2_alerts.chatbot_configuration_arn
}

output "monitored_instances" {
  description = "List of EC2 instance IDs being monitored (EKS nodes excluded)"
  value       = module.ec2_alerts.monitored_instances
}

output "cpu_alarm_arns" {
  description = "Map of InstanceId -> CPU alarm ARN"
  value       = module.ec2_alerts.cpu_alarm_arns
}

output "ram_alarm_arns" {
  description = "Map of InstanceId -> RAM alarm ARN"
  value       = module.ec2_alerts.ram_alarm_arns
}

output "disk_alarm_arns" {
  description = "Map of InstanceId -> Disk alarm ARN"
  value       = module.ec2_alerts.disk_alarm_arns
}

output "status_check_alarm_arns" {
  description = "Map of InstanceId -> StatusCheckFailed alarm ARN"
  value       = module.ec2_alerts.status_check_alarm_arns
}

output "network_alarm_arns" {
  description = "Map of InstanceId -> Network alarm ARN"
  value       = module.ec2_alerts.network_alarm_arns
}

output "alarm_count" {
  description = "Total number of CloudWatch alarms (5 x instance count)"
  value       = module.ec2_alerts.alarm_count
}
