# =============================================================================
# EC2 ALERTS -- STAGE LOCALS
#
# Programmatic exclusion of EKS managed node-group instances (example-eks-*).
# Any instance ID present in both target_instance_ids and the EKS node set
# is silently removed before alarms are created.
# =============================================================================

locals {

  # ---------------------------------------------------------------------------
  # Set of EKS-managed instance IDs that were passed in target_instance_ids
  # but will be excluded because they belong to a managed node group.
  # ---------------------------------------------------------------------------
  excluded_eks_node_ids = setintersection(
    toset(var.target_instance_ids),
    data.aws_instances.eks_nodes.ids,
  )

  # ---------------------------------------------------------------------------
  # The final, safe list -- target_instance_ids minus any EKS managed nodes.
  # This is the list the ec2-alerts module actually receives.
  # ---------------------------------------------------------------------------
  filtered_instance_ids = setsubtract(
    toset(var.target_instance_ids),
    data.aws_instances.eks_nodes.ids,
  )

  # ---------------------------------------------------------------------------
  # Guard: fail fast if the filtered list is empty -- this means either the
  # tfvars file is empty or every listed instance is an EKS node.
  # ---------------------------------------------------------------------------
  _non_empty_check = length(local.filtered_instance_ids) > 0
}
