#!/bin/bash
# SATC - delete EVERYTHING (run after your final screenshots). Empties versioned buckets first.
set -uo pipefail
read -rp "This deletes all SATC resources. Type DELETE to continue: " ok; [ "$ok" = "DELETE" ] || exit 1

echo "==> Removing any Auto Scaling groups created by CodeDeploy blue/green"
for g in $(aws autoscaling describe-auto-scaling-groups --query "AutoScalingGroups[?starts_with(AutoScalingGroupName,'CodeDeploy_satc')].AutoScalingGroupName" --output text); do
  aws autoscaling delete-auto-scaling-group --auto-scaling-group-name "$g" --force-delete && echo "   deleted $g"
done

echo "==> Stopping CloudTrail and Config so they stop writing to the audit bucket"
aws cloudtrail stop-logging --name satc-audit-trail 2>/dev/null || true
aws configservice stop-configuration-recorder --configuration-recorder-name satc-recorder 2>/dev/null || true

echo "==> Emptying S3 buckets (all versions)"
python3 - <<'PY'
import boto3
s3 = boto3.resource("s3")
for b in s3.buckets.all():
    if b.name.startswith("satc-"):
        b.object_versions.delete(); print("   emptied", b.name)
PY

for s in satc-cicd satc-monitoring satc-app satc-cache satc-data satc-security satc-network; do
  if aws cloudformation describe-stacks --stack-name "$s" >/dev/null 2>&1; then
    echo "==> Deleting $s ($(date +%T))"
    [ "$s" = "satc-app" ] && echo "   (Lambda VPC network interfaces can make this take 20-40 minutes - normal)"
    [ "$s" = "satc-security" ] && python3 -c "import boto3;[b.object_versions.delete() for b in boto3.resource('s3').buckets.all() if b.name.startswith('satc-audit-')]"
    aws cloudformation delete-stack --stack-name "$s"
    aws cloudformation wait stack-delete-complete --stack-name "$s" || echo "   !! $s did not delete cleanly - check the Events tab"
  fi
done
echo "==> Remaining satc log groups:"; aws logs describe-log-groups --log-group-name-prefix /satc --query 'logGroups[].logGroupName' --output text
echo "Done. The KMS key is scheduled for deletion in 7 days (no charge while pending). Check Billing > Bills tomorrow."
