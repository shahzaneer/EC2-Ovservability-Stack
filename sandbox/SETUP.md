# Sandbox Environment Setup

Test ground for Terraform EC2 alerts before applying to stage/production.
Everything here is safe to create and destroy — no production impact.

## Overview

| Detail | Value |
| ------ | ----- |
| AWS Region | `us-east-2` |
| Account | Sandbox account (separate from stage/prod) |
| Module | `../modules/ec2-alerts` |
| Purpose | Verify Terraform works, alarms fire, Slack receives notifications |

---

## Step 1: Configure AWS Credentials for Sandbox

```bash
aws configure list --profile sandbox
# Or set env vars:
export AWS_ACCESS_KEY_ID=AKIA...
export AWS_SECRET_ACCESS_KEY=...
export AWS_SESSION_TOKEN=...

# Verify you're in the sandbox account:
aws sts get-caller-identity --query "Account" --output text
```

---

## Step 2: Create a Test EC2 Instance

Create a basic t3.micro instance for testing. This is the instance that
Terraform will monitor.

```bash
# Get the default VPC ID
VPC_ID=$(aws ec2 describe-vpcs --region us-east-2 \
  --filters "Name=isDefault,Values=true" \
  --query "Vpcs[0].VpcId" --output text)

# Get a subnet in us-east-2a
SUBNET_ID=$(aws ec2 describe-subnets --region us-east-2 \
  --filters "Name=vpc-id,Values=$VPC_ID" "Name=availability-zone,Values=us-east-2a" \
  --query "Subnets[0].SubnetId" --output text)

# Get the latest Amazon Linux 2023 AMI
AMI_ID=$(aws ec2 describe-images --region us-east-2 \
  --owners amazon \
  --filters "Name=name,Values=al2023-ami-2023*-x86_64" "Name=state,Values=available" \
  --query "reverse(sort_by(Images, &CreationDate))[0].ImageId" --output text)

# Get the SSM instance profile (for CWAgent install)
PROFILE_NAME=$(aws iam list-instance-profiles \
  --query "InstanceProfiles[?contains(InstanceProfileName, 'SSM')].InstanceProfileName|[0]" \
  --output text)

# Create the instance
aws ec2 run-instances \
  --region us-east-2 \
  --image-id $AMI_ID \
  --instance-type t3.micro \
  --subnet-id $SUBNET_ID \
  --iam-instance-profile Name=$PROFILE_NAME \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=terraform-test-sandbox}]" \
  --associate-public-ip-address \
  --query "Instances[0].InstanceId" \
  --output text
```

> Wait ~30 seconds for the instance to reach `running` state.

### Confirm SSM is ready

```bash
INSTANCE_ID="<paste-the-instance-id-from-above>"

aws ssm describe-instance-information \
  --region us-east-2 \
  --filters "Key=InstanceIds,Values=$INSTANCE_ID" \
  --query "InstanceInformationList[0].PingStatus" \
  --output text
# Expected: Online
```

---

## Step 3: Add Instance to Terraform

Edit `terraform.tfvars` (copy from example first):

```bash
cp terraform.tfvars.example terraform.tfvars
```

Replace the placeholder with your test instance ID:

```hcl
target_instance_ids = [
  "i-0xxxxxxxxxxxxxxxx",
]
```

---

## Step 4: Set Slack Credentials

```bash
cp .env.example .env   # Already done — .env is pre-filled
source .env
```

---

## Step 5: Plan

```bash
terraform init
terraform plan
```

Expected in the plan:

| Output | Expected |
|--------|----------|
| `Plan` | `X to add, 0 to change, 0 to destroy` |
| `alarm_count` | `5` (1 instance × 5 alarms) |
| `excluded_eks_node_ids` | `[]` (no EKS in sandbox) |
| `monitored_instances` | Your test instance ID |

Review the plan carefully — show it to your senior. Nothing gets created yet.

---

## Step 6: Apply

```bash
terraform apply
```

Type `yes` when prompted. Terraform will create:

| Resource | What |
|----------|------|
| SNS Topic | `centralized-ec2-alerts-topic` |
| IAM Role | Chatbot role for reading alarm metadata |
| AWS Chatbot → Slack | Sends alarm/OK messages to configured channel |
| Status Check alarm | Fires if instance hardware fails |
| CPU alarm | > 85% CPU for 10 minutes |
| RAM alarm | > 85% RAM for 10 minutes (needs CWAgent) |
| Disk alarm | > 80% disk for 10 minutes (needs CWAgent) |
| Network alarm | > 10 GB egress in 10 minutes |
| CWAgent install | Installs and starts CloudWatch Agent via SSM |
| CWAgent policy | Attaches CloudWatchAgentServerPolicy to instance IAM role |

---

## Step 7: Verify

### Check alarms exist

```bash
aws cloudwatch describe-alarms --region us-east-2 \
  --alarm-name-prefix "cpu-high-" \
  --query "MetricAlarms[*].AlarmName" --output table
```

### Check CWAgent is publishing (wait ~60s after apply)

```bash
aws cloudwatch list-metrics --region us-east-2 \
  --namespace CWAgent --metric-name mem_used_percent \
  --query "Metrics[*].Dimensions[?Name=='InstanceId'].Value|[0][0]" \
  --output text
```

### Check Slack

AWS Chatbot posts a confirmation to the configured Slack channel
immediately after apply. Your senior can confirm it arrived.

### Trigger a test alarm (optional)

To prove alarms reach Slack, change the CPU threshold to 0 temporarily
(it fires immediately), then restore it:

```bash
aws cloudwatch set-alarm-state \
  --region us-east-2 \
  --alarm-name "cpu-high-<your-instance-id>" \
  --state-value ALARM \
  --state-reason "Manual test trigger"
```

You should see a red Slack card for this alarm.

---

## Step 8: Destroy (when done testing)

```bash
terraform destroy
```

Type `yes`. All Terraform-managed resources are removed.

Then terminate the test instance:

```bash
aws ec2 terminate-instances --region us-east-2 \
  --instance-ids i-0xxxxxxxxxxxxxxxx
```

---

## Cost Estimate

1 instance × $1.14 = **$1.14/month** while it exists.

Since this is a short-term test (hours/days), the actual cost is pennies.
Destroy completes in minutes, no ongoing charges.

---

## Tips for the Skeptical Senior

1. **`terraform plan` shows everything before anything happens** — no surprises.
2. **`terraform destroy` undoes everything** — one command, all resources gone.
3. **Sandbox is a separate AWS account** — zero risk to stage/prod.
4. **All resources are tagged** `Environment = "sandbox"` — easy to find and audit.
5. **The module is the same one used in stage/prod** — if sandbox works, stage/prod will too.
