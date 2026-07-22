# =============================================================================
# EC2 ALERTS -- SANDBOX LOCALS
#
# Programmatic exclusion of EKS managed node-group instances.
# Any instance ID present in both target_instance_ids and the EKS node set
# is silently removed before alarms are created.
# =============================================================================

locals {

  excluded_eks_node_ids = setintersection(
    toset(var.target_instance_ids),
    data.aws_instances.eks_nodes.ids,
  )

  filtered_instance_ids = setsubtract(
    toset(var.target_instance_ids),
    data.aws_instances.eks_nodes.ids,
  )

  _non_empty_check = length(local.filtered_instance_ids) > 0
}
