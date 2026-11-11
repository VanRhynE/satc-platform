#!/bin/bash
export AWS_PAGER=""
# SATC functional tests (Deliverable 5 B1). Run in CloudShell; screenshot the output.
set -uo pipefail
out() { aws cloudformation describe-stacks --stack-name "$1" --query "Stacks[0].Outputs[?OutputKey=='$2'].OutputValue" --output text; }
CF="https://$(out satc-app CloudFrontDomain)"; ALB=$(out satc-app AlbDnsName); SITE=$(out satc-app SiteBucketName)
PASS=0; FAIL=0
check() { if [ "$2" = "$3" ]; then echo "  PASS  $1 (got $2)"; PASS=$((PASS+1)); else echo "  FAIL  $1 (expected $3, got $2)"; FAIL=$((FAIL+1)); fi; }
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

echo "== Compute =="
ASG=$(out satc-app AutoScalingGroupName)
aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$ASG" \
  --query 'AutoScalingGroups[0].{Min:MinSize,Max:MaxSize,Desired:DesiredCapacity,Instances:Instances[].[InstanceId,AvailabilityZone,HealthStatus]}' --output json
aws elbv2 describe-target-health --target-group-arn "$(aws elbv2 describe-target-groups --names satc-app-tg --query 'TargetGroups[0].TargetGroupArn' --output text)" \
  --query 'TargetHealthDescriptions[].[Target.Id,TargetHealth.State]' --output table
check "App health via CloudFront -> ALB -> EC2" "$(code "$CF/app/health")" 200
for i in 1 2 3 4; do curl -s "$CF/app/health" | python3 -c 'import sys,json;d=json.load(sys.stdin);print("   served by",d["instance_id"],d["az"])'; done

echo "== Network / security groups =="
check "Direct ALB access blocked (origin header rule)" "$(code "http://$ALB/app/health")" 403
check "HTTP redirects to HTTPS on CloudFront" "$(code "http://${CF#https://}/")" 301
aws ec2 describe-security-groups --filters Name=group-name,Values='satc-sg-*' \
  --query 'SecurityGroups[].{Group:GroupName,Inbound:IpPermissions[].[IpProtocol,FromPort,ToPort,IpRanges[0].CidrIp,UserIdGroupPairs[0].GroupId]}' --output json
aws ec2 describe-route-tables --filters Name=tag:Name,Values='satc-*-rt' \
  --query 'RouteTables[].{Table:Tags[?Key==`Name`]|[0].Value,Routes:Routes[].[DestinationCidrBlock||DestinationPrefixListId,GatewayId||NatGatewayId]}' --output json

echo "== Storage =="
check "Static PWA served from S3 via CloudFront" "$(code "$CF/index.html")" 200
echo "   Cache headers (2nd request should be a CloudFront Hit):"
curl -s -o /dev/null -D - "$CF/index.html" | grep -iE '^(x-cache|age|cache-control)' | sed 's/^/     /'
curl -s -o /dev/null -D - "$CF/index.html" | grep -iE '^(x-cache|age)' | sed 's/^/     /'
check "S3 bucket is NOT publicly readable" "$(code "https://$SITE.s3.${AWS_REGION:-eu-north-1}.amazonaws.com/index.html")" 403
aws s3api get-public-access-block --bucket "$SITE" --output table
aws s3api get-bucket-encryption --bucket "$SITE" --query 'ServerSideEncryptionConfiguration.Rules[0]' --output table

echo "== Database (via the app) =="
check "Product catalogue from DynamoDB" "$(code "$CF/app/products")" 200
curl -s -D - -o /dev/null "$CF/app/products" | grep -i '^x-app-cache:' | sed 's/^/   Redis /'
check "Create order (transaction on RDS primary)" "$(code -X POST "$CF/app/orders" -H 'Content-Type: application/json' -d '{"customer_email":"func.test@satc-demo.example","currency":"USD","items":[{"product_id":"POT-001","qty":2,"unit_price":45}]}')" 201
check "Read orders (RDS read replica)" "$(code "$CF/app/orders")" 200
curl -s "$CF/app/db" | python3 -m json.tool
aws rds describe-db-instances --query 'DBInstances[].{Id:DBInstanceIdentifier,MultiAZ:MultiAZ,AZ:AvailabilityZone,Standby:SecondaryAvailabilityZone,Encrypted:StorageEncrypted,Backups:BackupRetentionPeriod,Public:PubliclyAccessible}' --output table
aws rds describe-db-snapshots --db-instance-identifier satc-postgres --query 'DBSnapshots[].[DBSnapshotIdentifier,SnapshotType,Status,SnapshotCreateTime]' --output table

echo "== Serverless API =="
check "API health (API Gateway -> Lambda)" "$(code "$CF/api/health")" 200
check "POST /api/orders without token rejected" "$(code -X POST "$CF/api/orders" -H 'Content-Type: application/json' -d '{"product_id":"POT-001","centre_id":"BW-GAB","qty":1}')" 401
TOKEN=$("$(dirname "$0")/token.sh")
check "POST /api/orders with Cognito token" "$(code -X POST "$CF/api/orders" -H "Authorization: $TOKEN" -H 'Content-Type: application/json' -d '{"product_id":"POT-001","centre_id":"BW-GAB","qty":1}')" 201
check "Request validation rejects bad body" "$(code -X POST "$CF/api/orders" -H "Authorization: $TOKEN" -H 'Content-Type: application/json' -d '{"product_id":"bad","qty":0}')" 400

echo; echo "RESULT: $PASS passed, $FAIL failed"
