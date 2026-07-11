# Production Environment Setup

## Overview

| Detail | Value |
| ------ | ----- |
| AWS Region | `us-east-2` |
| Account | `<PROD_ACCOUNT_ID>` |
| Instances | `<N>` confirmed |
| Module | `../modules/ec2-alerts` |

### Monitored Instances

<!-- TODO: Run discovery command below against the prod account, then fill in -->
| ID | Name | Type | Private IP |
| -- | ---- | ---- | ---------- |
| `<i-xxxxxxxxxxxxxxxxx>` | `<name>` | `<type>` | `<ip>` |
| `<i-xxxxxxxxxxxxxxxxx>` | `<name>` | `<type>` | `<ip>` |

### Excluded (EKS managed nodes)

<!-- TODO: After discovery, list any EKS nodes that carry the
     aws:eks:cluster-name tag. These will be auto-excluded if the
     EKS exclusion pattern from stage/ is added here. -->

| ID | Name | Cluster |
| -- | ---- | ------- |
| `<TBD>` | `<TBD>` | `<TBD>` |

---

## One-time Setup

### 1. Add EKS exclusion (optional but recommended)

If production has EKS managed node groups, copy the exclusion pattern from
staging:

```bash
cp ../stage/data.tf .
cp ../stage/locals.tf .
```

Then update `main.tf` to use the filtered list:

```hcl
# Before:
target_instance_ids = var.target_instance_ids

# After:
target_instance_ids = tolist(local.filtered_instance_ids)
```

And add the check block:

```hcl
check "filtered_instances_not_empty" {
  assert {
    condition     = local._non_empty_check
    error_message = "All target_instance_ids were excluded as EKS managed nodes."
  }
}
```

### 2. Discover instances

Run against the **production** AWS account:

```bash
aws ec2 describe-instances \
  --region us-east-2 \
  --filters "Name=instance-state-name,Values=running" \
  --query "Reservations[*].Instances[*].{Id:InstanceId,Name:Tags[?Key=='Name'].Value|[0],Type:InstanceType,PrivateIp:PrivateIpAddress,EKSCluster:Tags[?Key=='aws:eks:cluster-name'].Value|[0]}" \
  --output table
```

Review the output, exclude EKS nodes, and copy the remaining instance IDs into
`terraform.tfvars`.

### 3. Set Slack credentials

```bash
cp .env.example .env       # Create from stage/.env.example if it doesn't exist yet
vim .env
# Fill in:
#   TF_VAR_slack_team_id=T...    ← Production Slack workspace (may differ from staging)
#   TF_VAR_slack_channel_id=C... ← Production alert channel
```

---

## Pre-apply Checklist

### 1. AWS credentials — pointing at production

```bash
aws sts get-caller-identity --query "Account" --output text
# Verify this matches the production account ID
```

### 2. SSM agent — all target instances reachable

```bash
aws ssm describe-instance-information \
  --region us-east-2 \
  --filters "Key=InstanceIds,Values=<instance_id_1>,<instance_id_2>,..." \
  --query "InstanceInformationList[*].{Id:InstanceId,Status:PingStatus}" \
  --output table
```

Expected: all instances show `Online`.

### 3. EKS filter (if enabled) — verify correct exclusion

```bash
aws ec2 describe-instances \
  --region us-east-2 \
  --filters "Name=instance-state-name,Values=running" "Name=tag-key,Values=aws:eks:cluster-name" \
  --query "Reservations[*].Instances[*].InstanceId" \
  --output text
```

These should not appear in `monitored_instances` at plan time.

### 4. Slack credentials — env vars set

```bash
source .env
echo "Team: $TF_VAR_slack_team_id"
echo "Channel: $TF_VAR_slack_channel_id"
```

Both should be non-empty. May differ from staging credentials.

---

## Apply

```bash
cd prod

# Source Slack credentials
source .env

terraform init
terraform plan

# Verify in the plan output:
#   alarm_count = <N instances × 4>
#   New CWAgent SSM associations, alarms, and IAM policy attachments

terraform apply
```

---

## Post-apply Verification

### 1. CWAgent — confirm publishing

```bash
# Wait ~60 seconds after apply, then check for metrics
aws cloudwatch list-metrics \
  --region us-east-2 \
  --namespace CWAgent \
  --metric-name mem_used_percent \
  --query "Metrics[*].Dimensions[?Name=='InstanceId'].Value|[0][0]" \
  --output table
```

All target instances should appear.

### 2. Alarms — confirm they exist

```bash
aws cloudwatch describe-alarms \
  --region us-east-2 \
  --alarm-name-prefix "cpu-high-" \
  --query "MetricAlarms[*].AlarmName" \
  --output table
```

### 3. Slack — verify notification

AWS Chatbot posts a confirmation to the configured production Slack channel.
If it doesn't appear, verify:
- Production Slack workspace has approved the AWS Chatbot app
- `.env` contains the correct production team ID and channel ID

---

## Cost Estimate

<!-- TODO: Fill in after discovery -->
`<N>` instances × $1.1432 = **$`<N × 1.1432>`/month**

| Item | Calculation | Monthly |
| ---- | ----------- | ------- |
| Custom metrics (RAM + Disk) | `<N>` instances × 2 metrics × $0.30 | $`<N × 0.60>` |
| CloudWatch alarms | `<N>` instances × 5 alarms × $0.10 | $`<N × 0.50>` |
| PutMetricData API ingestion | `<N>` instances × (4,320 ÷ 1,000) × $0.01 | $`<N × 0.04>` |
| SNS notifications | $0.50/million | Negligible |
| AWS Chatbot → Slack | Free | $0 |
| **Total** | | **~$`<N × 1.14>`** |

Per-instance breakdown: custom metrics $0.60 + 5 alarms $0.50 + ingestion $0.0432 = **$1.1432/month**.

---

## Common Tasks

### Add a new instance

Edit `terraform.tfvars` — add the new instance ID to `target_instance_ids`,
then `terraform plan` + `terraform apply`.

### Remove a decommissioned instance

Remove its ID from `target_instance_ids` in `terraform.tfvars`, then
`terraform plan` + `terraform apply`.

### Rotate Slack credentials

```bash
vim .env
terraform apply
```
