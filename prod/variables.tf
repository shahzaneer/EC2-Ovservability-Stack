# =============================================================================
# EC2 ALERTS -- PRODUCTION VARIABLES
# =============================================================================

variable "aws_region" {
  description = "AWS region for all monitoring resources"
  type        = string
  default     = "us-east-2"
}

variable "target_instance_ids" {
  description = "List of EC2 instance IDs to monitor (EKS managed nodes excluded). Run describe-instances against the prod account to populate."
  type        = list(string)
}

variable "slack_team_id" {
  description = "Slack workspace/team ID for AWS Chatbot integration. May differ from staging if prod uses a separate workspace. Format: T0123456789."
  type        = string
  sensitive   = true
}

variable "slack_channel_id" {
  description = "Slack channel ID for production alerts. Format: C0123456789."
  type        = string
}
