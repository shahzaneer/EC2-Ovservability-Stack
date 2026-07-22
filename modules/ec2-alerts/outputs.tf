# =============================================================================
# EC2 ALERTS MODULE -- OUTPUTS
# =============================================================================

output "sns_topic_arn" {
  description = "ARN of the centralized EC2 alerts SNS topic"
  value       = aws_sns_topic.this.arn
}

output "chatbot_role_arn" {
  description = "ARN of the IAM role assumed by AWS Chatbot"
  value       = aws_iam_role.chatbot.arn
}

output "chatbot_configuration_arn" {
  description = "ARN of the AWS Chatbot Slack channel configuration"
  value       = aws_chatbot_slack_channel_configuration.this.chat_configuration_arn
}

output "monitored_instances" {
  description = "List of EC2 instance IDs being monitored"
  value       = var.target_instance_ids
}

output "cpu_alarm_arns" {
  description = "Map of InstanceId -> CPU alarm ARN"
  value       = { for id, alarm in aws_cloudwatch_metric_alarm.cpu_high : id => alarm.arn }
}

output "ram_alarm_arns" {
  description = "Map of InstanceId -> RAM alarm ARN"
  value       = { for id, alarm in aws_cloudwatch_metric_alarm.ram_high : id => alarm.arn }
}

output "disk_alarm_arns" {
  description = "Map of InstanceId -> Disk alarm ARN"
  value       = { for id, alarm in aws_cloudwatch_metric_alarm.disk_high : id => alarm.arn }
}

output "status_check_alarm_arns" {
  description = "Map of InstanceId -> StatusCheckFailed alarm ARN"
  value       = { for id, alarm in aws_cloudwatch_metric_alarm.status_check : id => alarm.arn }
}

output "network_alarm_arns" {
  description = "Map of InstanceId -> Network alarm ARN"
  value       = { for id, alarm in aws_cloudwatch_metric_alarm.network_high : id => alarm.arn }
}

output "alarm_count" {
  description = "Total number of CloudWatch alarms provisioned (5 x instance count)"
  value       = length(var.target_instance_ids) * 5
}
