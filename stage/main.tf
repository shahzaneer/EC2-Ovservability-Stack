# =============================================================================
# EC2 ALERTS -- STAGE (us-east-2)
#
# Thin wrapper that calls the reusable ec2-alerts module with staging
# instance IDs.  All alarm logic lives in ../modules/ec2-alerts.
#
# EKS managed node groups (example-eks-staging-*) are automatically
# excluded via the aws:eks:cluster-name tag filter in data.tf +
# setsubtract in locals.tf -- no manual filtering required.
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

  environment         = "staging"
  target_instance_ids = tolist(local.filtered_instance_ids)
  slack_team_id       = var.slack_team_id
  slack_channel_id    = var.slack_channel_id
}
