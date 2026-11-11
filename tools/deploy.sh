#!/bin/bash
export AWS_PAGER=""
# SATC - deploy CloudFormation stacks from AWS CloudShell.
# Usage:  ./tools/deploy.sh all            (everything except CI/CD)
#         ./tools/deploy.sh network|security|data|cache|app|monitoring|cicd
# Settings come from tools/config.env (created on first run).
set -euo pipefail
cd "$(dirname "$0")/.."
CFG=tools/config.env

if [ ! -f "$CFG" ]; then
  echo "First run - a few questions (saved to $CFG):"
  read -rp "  Your public IP for the admin SSH rule (from checkip.amazonaws.com, e.g. 102.65.1.2): " IP
  read -rp "  Email for CloudWatch alarm notifications: " EMAIL
  read -rp "  GitHub repository (owner/name) [VanRhynE/satc-platform]: " REPO
  read -rp "  Create RDS Multi-AZ standby? [true]: " MULTIAZ
  read -rp "  Create RDS read replica? [true]: " REPLICA
  read -rp "  Create ElastiCache Redis? [true]: " CACHE
  cat > "$CFG" <<CFGEOF
PROJECT=satc
ADMIN_CIDR=${IP}/32
ALERT_EMAIL=${EMAIL}
GITHUB_REPO=${REPO:-VanRhynE/satc-platform}
MULTI_AZ=${MULTIAZ:-true}
READ_REPLICA=${REPLICA:-true}
USE_CACHE=${CACHE:-true}
CFGEOF
fi
# shellcheck disable=SC1090
source "$CFG"
echo "Region: $(aws configure get region || echo "$AWS_REGION")  Account: $(aws sts get-caller-identity --query Account --output text)"

deploy() { # stack template [params...]
  local stack=$1 tpl=$2; shift 2
  echo; echo "==> Deploying ${stack} (${tpl}) - started $(date +%H:%M:%S)"
  local status
  status=$(aws cloudformation describe-stacks --stack-name "$stack" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || echo NONE)
  if [ "$status" = "ROLLBACK_COMPLETE" ]; then
    echo "   previous attempt failed (ROLLBACK_COMPLETE) - deleting it first"
    aws cloudformation delete-stack --stack-name "$stack"
    aws cloudformation wait stack-delete-complete --stack-name "$stack"
  fi
  aws cloudformation deploy --stack-name "$stack" --template-file "infra/$tpl" \
    --capabilities CAPABILITY_NAMED_IAM --no-fail-on-empty-changeset \
    --tags Project=SATC Owner=PL-van-Rhyn Environment=assessment \
    --parameter-overrides "$@" || {
      echo "!! ${stack} FAILED. Reason:"
      aws cloudformation describe-stack-events --stack-name "$stack" \
        --query "StackEvents[?contains(ResourceStatus,'FAILED') && ResourceStatusReason!='Resource creation cancelled'].[LogicalResourceId,ResourceStatusReason]" --output text | head -5
      exit 1; }
  echo "==> ${stack} complete $(date +%H:%M:%S)"
  aws cloudformation describe-stacks --stack-name "$stack" --query 'Stacks[0].Outputs[].[OutputKey,OutputValue]' --output table || true
}

network()    { deploy satc-network    01-network.yaml    ProjectName=$PROJECT AdminCidr=$ADMIN_CIDR; }
security()   { deploy satc-security   02-security.yaml   ProjectName=$PROJECT "RateLimitAction=${RATE_LIMIT_ACTION:-Block}"; }
data() {
  PGVER=$(aws rds describe-db-engine-versions --engine postgres --default-only --db-parameter-group-family postgres16 --query 'DBEngineVersions[0].EngineVersion' --output text)
  echo "Using PostgreSQL $PGVER (default minor version of 16 in this region)"
  deploy satc-data 03-data.yaml ProjectName=$PROJECT MultiAZ=$MULTI_AZ CreateReadReplica=$READ_REPLICA DBEngineVersion=$PGVER
}
cache()      { [ "$USE_CACHE" = "true" ] && deploy satc-cache 04-cache.yaml ProjectName=$PROJECT || echo "cache skipped"; }
app()        { deploy satc-app        05-app.yaml        ProjectName=$PROJECT UseReadReplica=$READ_REPLICA UseCache=$USE_CACHE "EnableOriginShield=${ORIGIN_SHIELD:-false}"; }
monitoring() { deploy satc-monitoring 06-monitoring.yaml ProjectName=$PROJECT AlertEmail=$ALERT_EMAIL; }
cicd()       { deploy satc-cicd       07-cicd.yaml       ProjectName=$PROJECT GitHubRepo=$GITHUB_REPO; }

case "${1:-}" in
  all) network; security; data; cache; app; monitoring
       echo; echo "All core stacks deployed. Next: ./tools/post-deploy.sh" ;;
  network|security|data|cache|app|monitoring|cicd) "$1" ;;
  *) echo "usage: $0 all|network|security|data|cache|app|monitoring|cicd"; exit 1 ;;
esac
