# =============================================================================
# EC2 ALERTS -- STAGE VARIABLES
# =============================================================================

variable "aws_region" {
  description = "AWS region for all monitoring resources"
  type        = string
  default     = "us-east-2"
}

variable "target_instance_ids" {
  description = <<EOT
    List of EC2 instance IDs to monitor.
    EKS managed node-group instances (tagged with aws:eks:cluster-name) are
    automatically excluded at plan time by data.tf + locals.tf.  You can
    safely paste the full output of `aws ec2 describe-instances` -- the
    filter removes example-eks-staging-* nodes automatically.
  EOT
  type        = list(string)
}

variable "slack_team_id" {
  description = "Slack workspace/team ID for AWS Chatbot integration. Format: T0123456789."
  type        = string
  sensitive   = true
}

variable "slack_channel_id" {
  description = "Slack channel ID where alerts are posted. Format: C0123456789."
  type        = string
}
