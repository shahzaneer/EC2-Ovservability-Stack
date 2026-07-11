# =============================================================================
# EC2 ALERTS MODULE — Reusable Monitoring & Alerting Blueprint
#
# Creates a centralized SNS → AWS Chatbot → Slack pipeline, plus 5
# CloudWatch alarms per instance (Status Check, CPU, RAM, Disk, Network)
# driven by for_each over var.target_instance_ids.
#
# Cost optimization: CPU, RAM, Disk, Network alarms use a 10-minute (600s)
# evaluation period. StatusCheckFailed uses a 2-minute period for fast
# detection of hardware/instance failures.
#   • 6 metric datapoints/hour vs 60 at 1-min → 10x cheaper API ingestion
#   • 1 alarm evaluation/period → 10x fewer evaluation charges
#   • 40 alarms × $0.10/month = ~$4.00/month for 8 instances in alarms
#   • Plus custom metrics (RAM/Disk) at $0.30/metric/month (see README)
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
# SNS TOPIC — Central Notification Channel
#
# All alarms fan into this single topic. AWS Chatbot reads from it and
# forwards formatted cards (red=ALARM, green=OK) to the configured Slack
# channel.  The InstanceId dimension on each alarm allows Chatbot to
# auto-resolve EC2 metadata (Name tag, hostname) in Slack messages.
# =============================================================================

resource "aws_sns_topic" "this" {
  name              = "centralized-ec2-alerts-topic"
  kms_master_key_id = "alias/aws/sns"

  tags = {
    Environment = var.environment
    Purpose     = "Centralized EC2 metric alarms → Slack via AWS Chatbot"
    ManagedBy   = "Terraform"
  }
}

# =============================================================================
# IAM ROLE — AWS Chatbot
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

# =============================================================================
# AWS CHATBOT → SLACK
#
# Native Slack integration via aws_chatbot_slack_channel_configuration
# (provider v5.x+).  No raw CloudFormation stacks needed.
# =============================================================================

resource "aws_chatbot_slack_channel_configuration" "this" {
  configuration_name = "ec2-alerts-slack-${var.environment}"
  iam_role_arn       = aws_iam_role.chatbot.arn
  slack_team_id      = var.slack_team_id
  slack_channel_id   = var.slack_channel_id
  sns_topic_arns     = [aws_sns_topic.this.arn]
  logging_level      = "ERROR"

  tags = {
    Purpose   = "EC2 alerting → Slack"
    ManagedBy = "Terraform"
  }
}

# =============================================================================
# ALARM BLUEPRINTS — 5 per instance, driven by for_each
#
# Each alarm binds BOTH alarm_actions AND ok_actions to the same SNS topic.
# This ensures Slack receives:
#   Red notification   — when threshold is breached (ALARM state)
#   Green notification  — when metric recovers (OK state)
#
# treat_missing_data = "notBreaching" ensures missing data (stopped instances,
# uninstalled CWAgent) won't trigger false alarms.
# =============================================================================

# ---------------------------------------------------------------------------
# ALARM 1 — CPU Utilization (> 85% Average, 10 min)
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  for_each = toset(var.target_instance_ids)

  alarm_name          = "cpu-high-${each.key}"
  alarm_description   = "CPU > 85% (avg, 10 min) on ${each.key}"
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
# ALARM 2 — Memory Utilization (> 85% Average, 10 min)
#
# PREREQUISITE: CloudWatch Agent must be installed on the instance and
# configured to publish the mem_used_percent metric to the CWAgent namespace.
#
# Uses a SEARCH expression to handle CWAgent dimension variability —
# some configurations append ImageId, InstanceType, etc. as extra
# dimensions.  SEARCH matches on InstanceId alone, ignoring extras.
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "ram_high" {
  for_each = toset(var.target_instance_ids)

  alarm_name          = "ram-high-${each.key}"
  alarm_description   = "RAM > 85% (avg, 10 min) on ${each.key} — requires CWAgent"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 85
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "m1"
    return_data = true
    expression  = "SEARCH('{CWAgent,InstanceId} MetricName=\"mem_used_percent\" InstanceId=\"${each.key}\"', 'Average', 600)"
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
# ALARM 3 — Disk Utilization (> 80% Maximum on root /, 10 min)
#
# PREREQUISITE: CloudWatch Agent must publish disk_used_percent for the
# root partition.
#
# SEARCH matches on InstanceId + path="/" regardless of extra dimensions
# (device, fstype) that the CWAgent may append.
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "disk_high" {
  for_each = toset(var.target_instance_ids)

  alarm_name          = "disk-high-${each.key}"
  alarm_description   = "Disk root / > 80% (max, 10 min) on ${each.key} — requires CWAgent"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 80
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "m1"
    return_data = true
    expression  = "SEARCH('{CWAgent,InstanceId,path} MetricName=\"disk_used_percent\" InstanceId=\"${each.key}\" path=\"/\"', 'Maximum', 600)"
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
# ALARM 4 — EC2 Status Check Failed (native, no agent needed)
#
# The #1 critical metric for EC2.  0 = healthy, 1 = instance-level failure
# (kernel panic, out of memory), 2 = system/hardware failure (power, network).
# 2-minute period catches failures fast.  This alarm requires no agent —
# it uses native AWS/EC2 metrics available on every instance.
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "status_check" {
  for_each = toset(var.target_instance_ids)

  alarm_name          = "status-check-failed-${each.key}"
  alarm_description   = "EC2 status check failed (instance or system) on ${each.key}"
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
# ALARM 5 — Network Egress (configurable threshold, default 10 GB Sum, 10 min)
#
# Threshold is tunable via var.network_threshold_bytes.  Default 10 GB
# (~133 Mbps sustained) catches unusual data movement without triggering
# on normal application traffic.  Raise for database/media instances,
# lower for lightweight API servers.
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "network_high" {
  for_each = toset(var.target_instance_ids)

  alarm_name          = "net-high-${each.key}"
  alarm_description   = "NetworkOut > ${var.network_threshold_bytes} bytes (sum, 10 min) on ${each.key}"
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
