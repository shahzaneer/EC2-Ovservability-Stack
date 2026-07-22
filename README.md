# EC2 Alerts -- Terraform Monitoring & Slack Alerting

CloudWatch alarms for EC2 instances, delivered to Slack via SNS + AWS Chatbot.
Five alarms per instance: **Status Check**, **CPU**, **RAM**, **Disk**, and **Network**.

---

## Architecture

```
 ┌──────────────────┐
 │   EC2 Instances   │
 └────────┬─────────┘
          │  CPU, RAM, Disk, Network metrics
          ▼
 ┌──────────────────┐
 │  CloudWatch Alarm │  5 per instance
 └────────┬─────────┘
          │  ALARM / OK
          ▼
 ┌──────────────────┐
 │    SNS Topic      │  centralized-ec2-alerts-topic
 └────────┬─────────┘
          │
          ▼
 ┌──────────────────┐
 │   AWS Chatbot     │  IAM role -> CloudWatchReadOnlyAccess
 │ (Slack config)    │  Resolves InstanceId -> Name tag for rich cards
 └────────┬─────────┘
          │
          ▼
 ┌──────────────────┐
 │      Slack        │  Red card = ALARM, Green card = OK
 └──────────────────┘
```

## Directory Structure

```
ec2-alerts/
├── modules/
│   └── ec2-alerts/                # Reusable module -- all logic lives here
│       ├── main.tf                #   SNS, IAM, Chatbot, 4x CloudWatch alarms
│       ├── cwagent.tf             #   CWAgent: IAM policy, SSM install & start
│       ├── variables.tf           #   environment, target_instance_ids, slack_*
│       └── outputs.tf             #   ARNs, monitored instances, alarm count
├── stage/                         # Staging environment (gitignored: tfvars, .env, SETUP.md)
│   ├── main.tf                    #   Module call + EKS exclusion check
│   ├── data.tf                    #   Discover running instances & EKS nodes
│   ├── locals.tf                  #   setsubtract -- remove EKS nodes from targets
│   ├── variables.tf               #   Environment variables
│   └── outputs.tf                 #   Alarm/output ARNs + excluded EKS node IDs
├── prod/                          # Production environment
│   ├── main.tf
│   ├── variables.tf
│   ├── outputs.tf
│   └── terraform.tfvars.example
├── .gitignore
└── README.md
```

## Repo Layout Note

Environment-specific configuration files are **gitignored**. When setting up a
new environment, you must create them from scratch:

| File | Environment | Purpose |
| :-- | :-- | :-- |
| `terraform.tfvars` | Both `stage/` and `prod/` | Instance IDs, AWS region, Slack credentials. Copy the structure from `prod/terraform.tfvars.example` and adapt. |
| `.env` | Both `stage/` and `prod/` | `TF_VAR_slack_team_id` and `TF_VAR_slack_channel_id`. Source before running Terraform. |
| `SETUP.md` | `stage/` | Local runbook -- instance inventory, checklists, and verification commands. |

The only checked-in `.example` is `prod/terraform.tfvars.example` (clean
placeholders). Use it as a template for both environments.

## EKS Node Exclusion

EKS managed node-group instances can be automatically excluded from monitoring
at plan time. The pattern:

1. **`data.tf`** -- query the EC2 API for all running instances carrying the
   `aws:eks:cluster-name` tag (applied automatically by EKS at launch).
2. **`locals.tf`** -- `setsubtract` removes EKS node IDs from `target_instance_ids`.
3. **`main.tf`** -- pass `tolist(local.filtered_instance_ids)` to the module
   instead of `var.target_instance_ids` directly.
4. A **`check` block** fails the plan if the filtered list is empty.

This pattern is currently implemented in `stage/`. To add it to another
environment, copy `stage/data.tf` and `stage/locals.tf`, and update the
environment's `main.tf` to use the filtered locals.

When the pattern is in place, you can safely paste the full output of
`aws ec2 describe-instances` into your `tfvars` file -- EKS nodes are
stripped automatically.

## CloudWatch Agent

The module automatically installs and starts the CloudWatch Agent via SSM on
every target instance (`modules/ec2-alerts/cwagent.tf`). This happens in three
steps:

| Step | Resource | What it does |
| ---- | -------- | ------------ |
| 1 | `aws_iam_role_policy_attachment` | Attaches `CloudWatchAgentServerPolicy` to each instance's IAM role |
| 2 | `aws_ssm_association` (install) | Installs the `AmazonCloudWatchAgent` package |
| 3 | `aws_ssm_association` (start) | Fetches config from SSM Parameter Store and starts the agent as a systemd service |

The agent runs continuously, publishing `mem_used_percent` and
`disk_used_percent` every 60 seconds. Status Check, CPU, and Network use native EC2 metrics
and work without the agent.

**Prerequisite:** Each EC2 instance must have the SSM agent installed and
running (managed AMIs include it by default).

Without the agent, RAM and Disk alarms stay in `INSUFFICIENT_DATA` and do not
trigger -- no false alarms.

### Agent Config (stored in SSM Parameter Store)

```json
{
  "agent": { "metrics_collection_interval": 60 },
  "metrics": {
    "append_dimensions": { "InstanceId": "${aws:InstanceId}" },
    "metrics_collected": {
      "mem":  { "measurement": ["mem_used_percent"] },
      "disk": { "measurement": ["disk_used_percent"], "resources": ["/"] }
    }
  }
}
```

## Cost Estimate

Per monitored EC2 instance:

| Item | Calculation | Monthly |
| ---- | ----------- | ------- |
| Custom metrics (RAM + Disk) | 2 metrics x $0.30 | $0.60 |
| CloudWatch alarms (5) | 5 alarms x $0.10 | $0.50 |
| PutMetricData API ingestion | (4,320 calls ÷ 1,000) x $0.01 | $0.04 |
| SNS notifications | $0.50/million | Negligible |
| AWS Chatbot -> Slack | Free | $0 |
| **Total** | | **~$1.14** |

Status Check, CPU, and Network use native EC2 metrics (free). The 4,320 API calls/month
comes from 2 custom metrics x 1,440 samples/day x 30 days at 60-second
intervals.

## Prerequisites

| Requirement | Notes |
| ----------- | ----- |
| Terraform ≥ 1.5.0 | Required for `check` blocks |
| AWS provider ≥ 5.0 | Required for `aws_chatbot_slack_channel_configuration` |
| AWS credentials | Env vars, `~/.aws/credentials`, or IAM instance role |
| SSM agent on EC2 instances | Included in managed AMIs by default |
| Slack workspace | Team ID from Slack Admin -> About This Workspace |

## Getting Started

### 1. Set Slack credentials

Create `.env` inside `stage/` and/or `prod/` (gitignored):

```bash
cat > .env << 'EOF'
TF_VAR_slack_team_id=T...
TF_VAR_slack_channel_id=C...
EOF
# T...  ← Slack Admin -> About This Workspace
# C...  ← Channel -> Copy Link -> extract from URL
```

### 2. Discover instances

```bash
aws ec2 describe-instances \
  --region us-east-2 \
  --filters "Name=instance-state-name,Values=running" \
  --query "Reservations[*].Instances[*].{Id:InstanceId,Name:Tags[?Key=='Name'].Value|[0],Type:InstanceType,PrivateIp:PrivateIpAddress}" \
  --output table
```

Copy the IDs into your environment's `terraform.tfvars`.

### 3. Apply

```bash
cd <environment>        # stage/ or prod/

source .env             # Load Slack credentials

terraform init
terraform plan          # Review excluded EKS node IDs and alarm count
terraform apply
```

## Alarms Reference

| Alarm | Metric | Statistic | Period | Threshold |
| ----- | ------ | --------- | ------ | --------- |
| Status Check | `StatusCheckFailed` | Maximum | 2 min | > 0 (any failure) |
| CPU High | `CPUUtilization` | Average | 10 min | > 85% |
| RAM High | `mem_used_percent` | Average | 10 min | > 85% |
| Disk High | `disk_used_percent` | Maximum | 10 min | > 80% |
| Network High | `NetworkOut` | Sum | 10 min | > 10 GB (configurable) |

All alarms use `treat_missing_data = "notBreaching"` -- stopped instances or a
missing agent will not trigger false positives.
