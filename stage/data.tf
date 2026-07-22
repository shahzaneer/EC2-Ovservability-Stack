# =============================================================================
# EC2 ALERTS -- STAGE DATA SOURCES
#
# Dynamically discovers all running EC2 instances in us-east-2.  The
# eks_nodes data source identifies EKS managed node-group instances by
# their aws:eks:cluster-name tag.  These are automatically excluded from
# monitoring via the set logic in locals.tf.
# =============================================================================

# All running instances (used for cross-referencing; not directly consumed)
data "aws_instances" "all_running" {
  filter {
    name   = "instance-state-name"
    values = ["running"]
  }
}

# EKS managed node-group instances -- identified by the presence of the
# aws:eks:cluster-name tag that EKS automatically applies at launch.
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
