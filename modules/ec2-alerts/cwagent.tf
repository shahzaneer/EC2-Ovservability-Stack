# =============================================================================
# CLOUDWATCH AGENT — Install, Configure & Start via SSM
#
# The CWAgent is required for RAM and Disk alarms (CPU/Network use native
# EC2 metrics and work without any agent).
#
# Three-step pipeline, all driven by var.target_instance_ids:
#   1. Attach CloudWatchAgentServerPolicy to each instance's IAM role
#   2. Install the AmazonCloudWatchAgent package via SSM
#   3. Fetch config from SSM Parameter Store & start the agent as a
#      systemd service — it runs continuously, publishing mem_used_percent
#      and disk_used_percent every 60 seconds
#
# Idempotent: re-applying Terraform is safe.  Install skips if the
# package is already present, fetch-config -s restarts gracefully.
# =============================================================================

# ---------------------------------------------------------------------------
# Look up each target instance to discover its IAM instance profile
# ---------------------------------------------------------------------------
data "aws_instance" "targets" {
  for_each = toset(var.target_instance_ids)

  instance_id = each.key
}

# ---------------------------------------------------------------------------
# Resolve instance profiles → IAM role names
# ---------------------------------------------------------------------------
data "aws_iam_instance_profile" "profiles" {
  for_each = toset(var.target_instance_ids)

  name = element(
    split("/", data.aws_instance.targets[each.key].iam_instance_profile),
    1,
  )
}

locals {
  # Map of InstanceId → IAM role name
  cwagent_role_names = {
    for id, profile in data.aws_iam_instance_profile.profiles :
    id => profile.role_name
  }
}

# ---------------------------------------------------------------------------
# Attach CloudWatchAgentServerPolicy to each instance's IAM role
#
# This AWS-managed policy grants the CWAgent permission to publish
# metric data to CloudWatch.  Without it the agent starts but metrics
# never appear.
# ---------------------------------------------------------------------------
resource "aws_iam_role_policy_attachment" "cwagent" {
  for_each = local.cwagent_role_names

  role       = each.value
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# ---------------------------------------------------------------------------
# Store the agent config in SSM Parameter Store
#
# The config tells the agent which metrics to collect.  We collect only
# what our alarms need:
#   mem  — mem_used_percent   (RAM alarm)
#   disk — disk_used_percent  (Disk alarm, root partition only)
#
# {instance_id} is a CWAgent template variable auto-resolved at runtime
# so each instance gets its own InstanceId dimension.
# ---------------------------------------------------------------------------
resource "aws_ssm_parameter" "cwagent_config" {
  name = "/cwagent/${var.environment}/amazon-cloudwatch-agent"
  type = "String"
  value = jsonencode({
    agent = {
      metrics_collection_interval = 60
      run_as_user                 = "root"
    }
    metrics = {
      append_dimensions = {
        InstanceId = "$${aws:InstanceId}"
      }
      metrics_collected = {
        mem = {
          measurement = ["mem_used_percent"]
        }
        disk = {
          measurement = ["disk_used_percent"]
          resources   = ["/"]
        }
      }
    }
  })

  tags = {
    Environment = var.environment
    Purpose     = "CloudWatch Agent configuration for EC2 metric collection"
    ManagedBy   = "Terraform"
  }
}

# ---------------------------------------------------------------------------
# SSM Association — Install the CloudWatch Agent package
#
# Uses the AWS-managed SSM document AWS-ConfigureAWSPackage.
# Idempotent: Install is a no-op if the package is already present.
# ---------------------------------------------------------------------------
resource "aws_ssm_association" "install_cwagent" {
  name = "AWS-ConfigureAWSPackage"

  targets {
    key    = "InstanceIds"
    values = var.target_instance_ids
  }

  parameters = {
    action = "Install"
    name   = "AmazonCloudWatchAgent"
  }
}

# ---------------------------------------------------------------------------
# SSM Association — Start the agent with the config from SSM
#
# fetch-config pulls the JSON from ssm:/cwagent/{env}/... and writes
# it to /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json.
# The -s flag starts the agent as a systemd service that persists across
# reboots; it begins publishing metrics within ~60 seconds.
# ---------------------------------------------------------------------------
resource "aws_ssm_association" "start_cwagent" {
  name = "AWS-RunShellScript"

  depends_on = [
    aws_ssm_association.install_cwagent,
    aws_ssm_parameter.cwagent_config,
  ]

  targets {
    key    = "InstanceIds"
    values = var.target_instance_ids
  }

  parameters = {
    commands = jsonencode([
      "sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a fetch-config -m ec2 -s -c ssm:${aws_ssm_parameter.cwagent_config.name}"
    ])
  }

  # Override the default rate limit (2 associations/second) to handle
  # many instances gracefully.
  max_concurrency = "50%"
  max_errors      = "1"
}
