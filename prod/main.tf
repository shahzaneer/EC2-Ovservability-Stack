# =============================================================================
# EC2 ALERTS -- PRODUCTION (us-east-2)
#
# Thin wrapper that calls the reusable ec2-alerts module with production
# instance IDs. All alarm logic lives in ../modules/ec2-alerts.
#
# This will be applied against the production AWS account.
# Exclude EKS managed node groups from monitoring.
# =============================================================================

terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

module "ec2_alerts" {
  source = "../modules/ec2-alerts"

  environment         = "production"
  target_instance_ids = var.target_instance_ids
  slack_team_id       = var.slack_team_id
  slack_channel_id    = var.slack_channel_id
}
