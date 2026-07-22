# =============================================================================
# EC2 ALERTS MODULE -- Reusable Monitoring & Alerting Blueprint
#
# Creates a centralized SNS -> AWS Chatbot -> Slack pipeline, plus 5
# CloudWatch alarms per instance (Status Check, CPU, RAM, Disk, Network)
# driven by for_each over var.target_instance_ids.
#
# Cost optimization: CPU, RAM, Disk, Network alarms use a 10-minute (600s)
# evaluation period. StatusCheckFailed uses a 2-minute period for fast
# detection of hardware/instance failures.
#   - 6 metric datapoints/hour vs 60 at 1-min -> 10x cheaper API ingestion
#   - 1 alarm evaluation/period -> 10x fewer evaluation charges
#   - 40 alarms x $0.10/month = ~$4.00/month for 8 instances in alarms
#   - Plus custom metrics (RAM/Disk) at $0.30/metric/month (see README)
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

# =============================================================================
# SNS TOPIC -- Central Notification Channel
#
# All alarms fan into this single topic. AWS Chatbot reads from it and
# forwards formatted cards (red=ALARM, green=OK) to the configured Slack
# channel.  The InstanceId dimension on each alarm allows Chatbot to
# auto-resolve EC2 metadata (Name tag, hostname) in Slack messages.
# =============================================================================

resource "aws_sns_topic" "this" {
  name = "centralized-ec2-alerts-topic"

  tags = {
    Environment = var.environment
    Purpose     = "Centralized EC2 metric alarms Slack via AWS Chatbot"
    ManagedBy   = "Terraform"
  }
}

# =============================================================================
# IAM ROLE -- AWS Chatbot
#
# Chatbot assumes this role to read CloudWatch alarm metadata (dimensions,
# tags, etc.) so it can render rich Slack cards with EC2 hostnames and
# instance names automatically appended.
# =============================================================================

data "aws_iam_policy_document" "chatbot_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["chatbot.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "chatbot" {
  name               = "ec2-alerts-chatbot-role-${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.chatbot_assume.json

  tags = {
    Purpose   = "Allows AWS Chatbot to resolve CloudWatch alarm metadata for Slack cards"
    ManagedBy = "Terraform"
  }
}

resource "aws_iam_role_policy_attachment" "chatbot_cloudwatch_readonly" {
  role       = aws_iam_role.chatbot.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchReadOnlyAccess"
}

# Inline policy so AWS Chatbot can resolve the EC2 Name tag for
# rich Slack cards (shows "cpu-high-... | instance-name").
resource "aws_iam_role_policy" "chatbot_ec2_describe" {
  name = "ec2-describe-for-chatbot"
  role = aws_iam_role.chatbot.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ec2:DescribeInstances", "ec2:DescribeTags"]
      Resource = "*"
    }]
  })
}

# Deny policy used as a Chatbot guardrail — blocks dangerous
# EC2 actions (Stop, Terminate, Reboot) from Slack buttons.
resource "aws_iam_policy" "chatbot_safe_actions" {
  name        = "ec2-alerts-chatbot-safe-${var.environment}"
  description = "Blocks dangerous EC2 actions from Slack Chatbot"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Deny"
      Action = [
        "ec2:StartInstances",
        "ec2:StopInstances",
        "ec2:TerminateInstances",
        "ec2:RebootInstances",
      ]
      Resource = "*"
    }]
  })
}

# =============================================================================
# AWS CHATBOT -> SLACK
#
# Native Slack integration via aws_chatbot_slack_channel_configuration
# (provider v5.x+).  No raw CloudFormation stacks needed.
# =============================================================================

resource "aws_chatbot_slack_channel_configuration" "this" {
  configuration_name    = "ec2-alerts-slack-${var.environment}"
  iam_role_arn          = aws_iam_role.chatbot.arn
  slack_team_id         = var.slack_team_id
  slack_channel_id      = var.slack_channel_id
  sns_topic_arns        = [aws_sns_topic.this.arn]
  logging_level         = "ERROR"
  guardrail_policy_arns = [aws_iam_policy.chatbot_safe_actions.arn]

  tags = {
    Purpose   = "EC2 alerting Slack"
    ManagedBy = "Terraform"
  }
}

# Data lookup for instance Name tags — baked into alarm descriptions
# so Slack messages show the human-readable name without relying on
# Chatbot's IAM-based metadata resolution.
data "aws_instance" "alarm_targets" {
  for_each = toset(var.target_instance_ids)

  instance_id = each.key
}

# =============================================================================
# ALARM BLUEPRINTS -- 5 per instance, driven by for_each

locals {
  # InstanceId | NameTag (e.g., "i-abc123 | server-1-stg")
  instance_display = {
    for id, inst in data.aws_instance.alarm_targets :
    id => "${id} | ${try(inst.tags["Name"], id)}"
  }
}
#
# Each alarm binds BOTH alarm_actions AND ok_actions to the same SNS topic.
# This ensures Slack receives:
#   Red notification   -- when threshold is breached (ALARM state)
#   Green notification  -- when metric recovers (OK state)
#
# treat_missing_data = "notBreaching" ensures missing data (stopped instances,
# uninstalled CWAgent) won't trigger false alarms.
# =============================================================================

# ---------------------------------------------------------------------------
# ALARM 1 -- CPU Utilization (> 85% Average, 10 min)
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  for_each = toset(var.target_instance_ids)

  alarm_name          = "cpu-high-${each.key}"
  alarm_description   = "CPU > 85% (avg, 10 min) on ${local.instance_display[each.key]}"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "CPUUtilization"
  namespace           = "AWS/EC2"
  period              = 600
  statistic           = "Average"
  threshold           = 85
  treat_missing_data  = "notBreaching"

  dimensions = {
    InstanceId = each.key
  }

  alarm_actions = [aws_sns_topic.this.arn]
  ok_actions    = [aws_sns_topic.this.arn]

  tags = {
    InstanceId  = each.key
    Metric      = "CPU"
    Environment = var.environment
    ManagedBy   = "Terraform"
  }
}

# ---------------------------------------------------------------------------
# ALARM 2 -- Memory Utilization (> 85% Average, 10 min)
#
# PREREQUISITE: CloudWatch Agent must be installed on the instance and
# configured to publish the mem_used_percent metric to the CWAgent namespace.
#
# Uses aggregation_dimensions in CWAgent config (see cwagent.tf) to
# ensure only InstanceId appears as a dimension -- no extra ImageId,
# InstanceType.  A direct metric block is safe and simpler than SEARCH.
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "ram_high" {
  for_each = toset(var.target_instance_ids)

  alarm_name          = "ram-high-${each.key}"
  alarm_description   = "RAM > 85% (avg, 10 min) on ${local.instance_display[each.key]} -- requires CWAgent"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 85
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "m1"
    return_data = true

    metric {
      metric_name = "mem_used_percent"
      namespace   = "CWAgent"
      period      = 600
      stat        = "Average"
      dimensions  = { InstanceId = each.key }
    }
  }

  alarm_actions = [aws_sns_topic.this.arn]
  ok_actions    = [aws_sns_topic.this.arn]

  tags = {
    InstanceId  = each.key
    Metric      = "RAM"
    Environment = var.environment
    ManagedBy   = "Terraform"
  }
}

# ---------------------------------------------------------------------------
# ALARM 3 -- Disk Utilization (> 80% Maximum on root /, 10 min)
#
# PREREQUISITE: CloudWatch Agent must publish disk_used_percent for the
# root partition.
#
# Uses aggregation_dimensions + direct metric block (see cwagent.tf).
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "disk_high" {
  for_each = toset(var.target_instance_ids)

  alarm_name          = "disk-high-${each.key}"
  alarm_description   = "Disk root / > 80% (max, 10 min) on ${local.instance_display[each.key]} -- requires CWAgent"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 80
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "m1"
    return_data = true

    metric {
      metric_name = "disk_used_percent"
      namespace   = "CWAgent"
      period      = 600
      stat        = "Maximum"
      dimensions  = { InstanceId = each.key, path = "/" }
    }
  }

  alarm_actions = [aws_sns_topic.this.arn]
  ok_actions    = [aws_sns_topic.this.arn]

  tags = {
    InstanceId  = each.key
    Metric      = "Disk"
    Environment = var.environment
    ManagedBy   = "Terraform"
  }
}

# ---------------------------------------------------------------------------
# ALARM 4 -- EC2 Status Check Failed (native, no agent needed)
#
# The #1 critical metric for EC2.  0 = healthy, 1 = instance-level failure
# (kernel panic, out of memory), 2 = system/hardware failure (power, network).
# 2-minute period catches failures fast.  This alarm requires no agent --
# it uses native AWS/EC2 metrics available on every instance.
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "status_check" {
  for_each = toset(var.target_instance_ids)

  alarm_name          = "status-check-failed-${each.key}"
  alarm_description   = "EC2 status check failed (instance or system) on ${local.instance_display[each.key]}"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "StatusCheckFailed"
  namespace           = "AWS/EC2"
  period              = 120
  statistic           = "Maximum"
  threshold           = 0
  treat_missing_data  = "notBreaching"

  dimensions = {
    InstanceId = each.key
  }

  alarm_actions = [aws_sns_topic.this.arn]
  ok_actions    = [aws_sns_topic.this.arn]

  tags = {
    InstanceId  = each.key
    Metric      = "StatusCheckFailed"
    Environment = var.environment
    ManagedBy   = "Terraform"
  }
}

# ---------------------------------------------------------------------------
# ALARM 5 -- Network Egress (configurable threshold, default 10 GB Sum, 10 min)
#
# Threshold is tunable via var.network_threshold_bytes.  Default 10 GB
# (~133 Mbps sustained) catches unusual data movement without triggering
# on normal application traffic.  Raise for database/media instances,
# lower for lightweight API servers.
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "network_high" {
  for_each = toset(var.target_instance_ids)

  alarm_name          = "net-high-${each.key}"
  alarm_description   = "NetworkOut > ${var.network_threshold_bytes} bytes (sum, 10 min) on ${local.instance_display[each.key]}"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "NetworkOut"
  namespace           = "AWS/EC2"
  period              = 600
  statistic           = "Sum"
  threshold           = var.network_threshold_bytes
  treat_missing_data  = "notBreaching"

  dimensions = {
    InstanceId = each.key
  }

  alarm_actions = [aws_sns_topic.this.arn]
  ok_actions    = [aws_sns_topic.this.arn]

  tags = {
    InstanceId  = each.key
    Metric      = "NetworkOut"
    Environment = var.environment
    ManagedBy   = "Terraform"
  }
}
