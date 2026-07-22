# =============================================================================
# EC2 ALERTS -- SANDBOX DATA SOURCES
#
# Dynamically discovers all running EC2 instances in us-east-2.  The
# eks_nodes data source identifies EKS managed node-group instances by
# their aws:eks:cluster-name tag.  These are automatically excluded.
# =============================================================================

data "aws_instances" "all_running" {
  filter {
    name   = "instance-state-name"
    values = ["running"]
  }
}

data "aws_instances" "eks_nodes" {
  filter {
    name   = "instance-state-name"
    values = ["running"]
  }

  filter {
    name   = "tag-key"
    values = ["aws:eks:cluster-name"]
  }
}
