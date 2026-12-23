# Staging Environment Setup

## Overview

| Detail | Value |
| ------ | ----- |
| AWS Region | `us-east-2` |
| Account | `<ACCOUNT_ID>` |
| Instances | 4 standalone (EKS nodes excluded) |
| Module | `../modules/ec2-alerts` |

### Monitored Instances

| ID | Name | Type | Private IP |
| -- | ---- | ---- | ---------- |
| `i-0aaaaaaaaaaaaaaa1` | server-1-stg | t3.small | 192.0.2.11 |
| `i-0aaaaaaaaaaaaaaa2` | server-2-stg | r6a.large | 192.0.2.12 |
| `i-0aaaaaaaaaaaaaaa3` | server-3-stg | t3a.small | 192.0.2.13 |
| `i-0aaaaaaaaaaaaaaa4` | server-4-stg | t3.small | 192.0.2.14 |

### Excluded (EKS managed nodes)

| ID | Name | Cluster |
| -- | ---- | ------- |
| `i-0bbbbbbbbbbbbbbb1` | example-eks-staging-Node | example-eks |
| `i-0bbbbbbbbbbbbbbb2` | example-eks-staging-Node | example-eks |
| `i-0bbbbbbbbbbbbbbb3` | example-eks-staging-Node | example-eks |
| `i-0bbbbbbbbbbbbbbb4` | example-eks-staging-Node | example-eks |

These are automatically filtered by `data.tf` + `locals.tf` via the
`aws:eks:cluster-name` tag. No manual exclusion needed.

---

## Pre-apply Checklist

Run these checks in order before `terraform apply`:

### 1. AWS credentials — pointing at staging

```bash
aws sts get-caller-identity --query "Account" --output text
# Expected: <ACCOUNT_ID>
```

### 2. SSM agent — all 4 instances reachable

```bash
aws ssm describe-instance-information \
  --region us-east-2 \
  --filters "Key=InstanceIds,Values=i-0aaaaaaaaaaaaaaa1,i-0aaaaaaaaaaaaaaa2,i-0aaaaaaaaaaaaaaa3,i-0aaaaaaaaaaaaaaa4" \
  --query "InstanceInformationList[*].{Id:InstanceId,Status:PingStatus}" \
  --output table
```

Expected: all 4 show `Online`. If any are missing, the CWAgent install via SSM
will fail for that instance.

### 3. EKS filter — verify correct exclusion

```bash
aws ec2 describe-instances \
  --region us-east-2 \
  --filters "Name=instance-state-name,Values=running" "Name=tag-key,Values=aws:eks:cluster-name" \
  --query "Reservations[*].Instances[*].InstanceId" \
  --output text
```

Should return only the 4 EKS node IDs listed above. These will be excluded at
plan time.

### 4. Slack credentials — env vars set

```bash
source .env
echo "Team: $TF_VAR_slack_team_id"
echo "Channel: $TF_VAR_slack_channel_id"
```

Both should be non-empty. Format: `T...` and `C...`.

---

## Apply

```bash
cd stage

# Source Slack credentials (one-time per shell session)
source .env

# Initialize (first time or after module changes)
terraform init

# Plan — review before applying
terraform plan

# Expected outputs in plan:
#   excluded_eks_node_ids   = [] (unless EKS IDs were accidentally added to tfvars)
#   alarm_count             = 20 (4 instances × 5 alarms)
#   +3 SSM associations per instance (install, start, config parameter)

# Apply
terraform apply
```

---

## Post-apply Verification

### 1. CWAgent — confirm it's running and publishing

```bash
# Check SSM association status
aws ssm describe-association \
  --region us-east-2 \
  --association-id "$(aws ssm list-associations --region us-east-2 --query "Associations[?contains(Name,'AmazonCloudWatchAgent')].AssociationId" --output text | head -1)" \
  --query "AssociationDescription.Status" \
  --output text

# Wait ~60 seconds, then verify metrics exist
for id in i-0aaaaaaaaaaaaaaa1 i-0aaaaaaaaaaaaaaa2 i-0aaaaaaaaaaaaaaa3 i-0aaaaaaaaaaaaaaa4; do
  echo "=== $id ==="
  aws cloudwatch get-metric-statistics \
    --region us-east-2 \
    --namespace CWAgent \
    --metric-name mem_used_percent \
    --dimensions Name=InstanceId,Value="$id" \
    --start-time "$(date -u -v-5M +%Y-%m-%dT%H:%M:%SZ)" \
    --end-time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --period 60 --statistics Average \
    --query "Datapoints | length(@)" \
    --output text
done
```

Expected: each instance returns at least 1 datapoint. If all return `0`, the
agent hasn't started or the IAM policy isn't attached yet.

### 2. Alarms — confirm they exist

```bash
aws cloudwatch describe-alarms \
  --region us-east-2 \
  --alarm-name-prefix "cpu-high-" \
  --query "MetricAlarms[*].AlarmName" \
  --output table
```

Should show 4 CPU alarms (one per instance).

### 3. Slack — verify notification arrives

After apply, AWS Chatbot should post a confirmation message to the configured
Slack channel. If it doesn't appear, check:
- Slack workspace approval for the AWS Chatbot app
- `slack_team_id` and `slack_channel_id` in `.env`

---

## Cost Estimate

4 instances × $1.1432 = **$4.57/month**

| Item | Calculation | Monthly |
| ---- | ----------- | ------- |
| Custom metrics (RAM + Disk) | 4 instances × 2 metrics × $0.30 | $2.40 |
| CloudWatch alarms | 4 instances × 5 alarms × $0.10 | $2.00 |
| PutMetricData API ingestion | 4 instances × (4,320 ÷ 1,000) × $0.01 | $0.17 |
| SNS notifications | $0.50/million | Negligible |
| AWS Chatbot → Slack | Free | $0 |
| **Total** | | **~$4.57** |

Per-instance breakdown: custom metrics $0.60 + 5 alarms $0.50 + ingestion $0.0432 = **$1.1432/month**.

---

## Common Tasks

### Add a new instance

Edit `terraform.tfvars` — add the new instance ID to `target_instance_ids`:

```hcl
target_instance_ids = [
  "i-0aaaaaaaaaaaaaaa1",
  "i-0aaaaaaaaaaaaaaa2",
  "i-0aaaaaaaaaaaaaaa3",
  "i-0aaaaaaaaaaaaaaa4",
  "i-NEW_INSTANCE_ID",
]
```

Run `terraform plan` + `terraform apply`. The new instance will get:
- 4 CloudWatch alarms (CPU, RAM, Disk, Network)
- CWAgent installed and configured via SSM
- `CloudWatchAgentServerPolicy` attached to its IAM role

### Remove a decommissioned instance

Remove its ID from `target_instance_ids` in `terraform.tfvars`, then
`terraform plan` + `terraform apply`. Alarms and SSM associations for that
instance are destroyed.

The CWAgent remains installed on the instance (SSM associations are detached
but the package stays). If the instance is being terminated anyway, this is
a non-issue.

### Rotate Slack credentials

```bash
vim .env
# Update TF_VAR_slack_team_id and/or TF_VAR_slack_channel_id
terraform apply
```

The new Chatbot configuration replaces the old one — alarms will start
routing to the new channel immediately.
