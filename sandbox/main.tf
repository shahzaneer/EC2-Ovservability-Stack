# =============================================================================
# EC2 ALERTS -- SANDBOX (us-east-2)
#
# Thin wrapper that calls the reusable ec2-alerts module with sandbox
# instance IDs.  All alarm logic lives in ../modules/ec2-alerts.
#
# Used for testing before applying to stage/production.
# EKS managed node groups are automatically excluded via data.tf +
# setsubtract in locals.tf.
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

check "filtered_instances_not_empty" {
  assert {
    condition     = local._non_empty_check
    error_message = "All target_instance_ids were excluded as EKS managed nodes. Verify your terraform.tfvars does not contain only EKS node IDs."
  }
}

module "ec2_alerts" {
  source = "../modules/ec2-alerts"

  environment         = "sandbox"
  target_instance_ids = tolist(local.filtered_instance_ids)
  slack_team_id       = var.slack_team_id
  slack_channel_id    = var.slack_channel_id
}
