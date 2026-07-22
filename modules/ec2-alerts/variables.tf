# =============================================================================
# EC2 ALERTS MODULE -- VARIABLES
# =============================================================================

variable "environment" {
  description = "Deployment environment name used for resource naming and tagging (e.g., staging, production)"
  type        = string

  validation {
    condition     = can(regex("^(staging|production|sandbox)$", var.environment))
    error_message = "environment must be \"staging\", \"production\", or \"sandbox\""
  }
}

variable "target_instance_ids" {
  description = "List of EC2 instance IDs to monitor (5 alarms created per instance). EKS managed node groups should be excluded."
  type        = list(string)
}

variable "network_threshold_bytes" {
  description = "NetworkOut threshold in bytes over a 10-minute window. Default 10 GB catches unusual egress without false positives from normal traffic. Tune higher for bandwidth-heavy instances (databases, media servers) or lower for lightweight API servers."
  type        = number
  default     = 10737418240
}

variable "slack_team_id" {
  description = "Slack workspace/team ID for AWS Chatbot integration. Found at: Slack Admin -> About This Workspace -> Team ID. Format: T0123456789."
  type        = string
  sensitive   = true
}

variable "slack_channel_id" {
  description = "Slack channel ID where alerts are posted. Right-click the channel -> Copy Link -> extract ID from URL. Format: C0123456789."
  type        = string
}
