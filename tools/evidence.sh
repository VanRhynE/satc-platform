#!/bin/bash
# SATC - print configuration evidence per section, ready to screenshot.
# Usage: ./tools/evidence.sh compute|storage|database|network|security|monitoring|iac
export AWS_PAGER=""
ACCT=$(aws sts get-caller-identity --query Account --output text)
REGION=${AWS_REGION:-$(aws configure get region)}
banner() { echo; echo "=================================================================="; echo " SATC EVIDENCE - $1"; echo " Account $ACCT | Region $REGION | $(date '+%Y-%m-%d %H:%M %Z')"; echo "=================================================================="; }
title() { echo; echo "--- $1 ---"; }

compute() {
  banner "COMPUTE (Deliverable 3A.1)"
  title "EC2 instances"
  aws ec2 describe-instances --filters Name=tag:Name,Values='satc-*' Name=instance-state-name,Values=running \
    --query 'Reservations[].Instances[].{Name:Tags[?Key==`Name`]|[0].Value,Id:InstanceId,Type:InstanceType,AZ:Placement.AvailabilityZone,AMI:ImageId,State:State.Name,IMDSv2:MetadataOptions.HttpTokens}' --output table
  AMI=$(aws ec2 describe-instances --filters Name=tag:Name,Values=satc-app Name=instance-state-name,Values=running --query 'Reservations[0].Instances[0].ImageId' --output text)
  title "AMI selection"
  aws ec2 describe-images --image-ids "$AMI" --query 'Images[0].{AMI:ImageId,Name:Name,Owner:ImageOwnerAlias,Arch:Architecture,Created:CreationDate}' --output table
  title "Launch template"
  aws ec2 describe-launch-template-versions --launch-template-name satc-app-lt --versions '$Latest' \
    --query 'LaunchTemplateVersions[0].LaunchTemplateData.{Type:InstanceType,Profile:IamInstanceProfile.Arn,IMDS:MetadataOptions.HttpTokens,Volume:BlockDeviceMappings[0].Ebs}' --output json
  title "Auto Scaling group"
  aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names satc-app-asg \
    --query 'AutoScalingGroups[0].{Min:MinSize,Desired:DesiredCapacity,Max:MaxSize,Health:HealthCheckType,Grace:HealthCheckGracePeriod,Cooldown:DefaultCooldown,AZs:join(`, `,AvailabilityZones)}' --output table
  title "Scaling policies"
  aws autoscaling describe-policies --auto-scaling-group-name satc-app-asg \
    --query 'ScalingPolicies[].{Type:PolicyType,Metric:TargetTrackingConfiguration.PredefinedMetricSpecification.PredefinedMetricType,Target:TargetTrackingConfiguration.TargetValue,Warmup:EstimatedInstanceWarmup}' --output table
  title "Load balancer targets"
  TG=$(aws elbv2 describe-target-groups --names satc-app-tg --query 'TargetGroups[0].TargetGroupArn' --output text)
  aws elbv2 describe-target-health --target-group-arn "$TG" --query 'TargetHealthDescriptions[].{Instance:Target.Id,Port:Target.Port,Health:TargetHealth.State}' --output table
  title "ALB listener rules"
  ALB=$(aws elbv2 describe-load-balancers --names satc-alb --query 'LoadBalancers[0].LoadBalancerArn' --output text)
  L=$(aws elbv2 describe-listeners --load-balancer-arn "$ALB" --query 'Listeners[0].ListenerArn' --output text)
  aws elbv2 describe-rules --listener-arn "$L" --query 'Rules[].{Priority:Priority,Condition:Conditions[0].HttpHeaderConfig.HttpHeaderName,Action:Actions[0].Type,Status:Actions[0].FixedResponseConfig.StatusCode}' --output table
  title "Lambda functions (environment variables, tracing)"
  for f in satc-order-api satc-fulfilment; do
    aws lambda get-function-configuration --function-name $f --query '{Function:FunctionName,Runtime:Runtime,Memory:MemorySize,Tracing:TracingConfig.Mode,VPC:VpcConfig.VpcId,Env:Environment.Variables}' --output json
  done
}

storage() {
  banner "STORAGE (Deliverable 3A.2)"
  title "S3 buckets: versioning / encryption / public access"
  printf "%-32s %-10s %-9s %s\n" BUCKET VERSIONING ENCRYPT "PUBLIC-ACCESS-BLOCK (ACLs,Policy,IgnoreACLs,Restrict)"
  for b in $(aws s3api list-buckets --query "Buckets[?starts_with(Name,'satc-')].Name" --output text); do
    printf "%-32s %-10s %-9s %s\n" "$b" "$(aws s3api get-bucket-versioning --bucket $b --query Status --output text)" \
      "$(aws s3api get-bucket-encryption --bucket $b --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm' --output text)" \
      "$(aws s3api get-public-access-block --bucket $b --query 'PublicAccessBlockConfiguration.[BlockPublicAcls,BlockPublicPolicy,IgnorePublicAcls,RestrictPublicBuckets]' --output text | tr '\t' ',')"
  done
  title "Site bucket policy (CloudFront Origin Access Control only)"
  aws s3api get-bucket-policy --bucket satc-site-$ACCT --query Policy --output text | python3 -m json.tool
  title "Media bucket lifecycle rules"
  aws s3api get-bucket-lifecycle-configuration --bucket satc-media-$ACCT --query 'Rules[].{Id:ID,Transitions:Transitions,NoncurrentExpiry:NoncurrentVersionExpiration.NoncurrentDays}' --output json
  title "EBS volumes"
  aws ec2 describe-volumes --filters Name=tag:Name,Values=satc-app-root --query 'Volumes[].{Volume:VolumeId,Type:VolumeType,SizeGiB:Size,IOPS:Iops,Throughput:Throughput,Encrypted:Encrypted,AZ:AvailabilityZone}' --output table
  title "CloudFront origins and behaviours"
  D=$(aws cloudformation describe-stacks --stack-name satc-app --query "Stacks[0].Outputs[?OutputKey=='DistributionId'].OutputValue" --output text)
  aws cloudfront get-distribution-config --id "$D" --query '{Origins:DistributionConfig.Origins.Items[].{Id:Id,Domain:DomainName,OAC:OriginAccessControlId}, DefaultTTLPolicy:DistributionConfig.DefaultCacheBehavior.CachePolicyId, HTTPS:DistributionConfig.DefaultCacheBehavior.ViewerProtocolPolicy, Compress:DistributionConfig.DefaultCacheBehavior.Compress, Paths:DistributionConfig.CacheBehaviors.Items[].PathPattern}' --output json
}

database() {
  banner "DATABASE (Deliverable 3A.3)"
  title "RDS instances"
  aws rds describe-db-instances --query 'DBInstances[].{Id:DBInstanceIdentifier,Engine:join(` `,[Engine,EngineVersion]),Class:DBInstanceClass,MultiAZ:MultiAZ,AZ:AvailabilityZone,Standby:SecondaryAvailabilityZone,Encrypted:StorageEncrypted,Public:PubliclyAccessible,Backups:BackupRetentionPeriod,ReplicaOf:ReadReplicaSourceDBInstanceIdentifier}' --output table
  title "Automated backups / snapshots"
  aws rds describe-db-snapshots --db-instance-identifier satc-postgres --query 'DBSnapshots[].{Snapshot:DBSnapshotIdentifier,Type:SnapshotType,Status:Status,Encrypted:Encrypted,Time:SnapshotCreateTime}' --output table
  title "Parameter group (TLS + slow query logging)"
  aws rds describe-db-parameters --db-parameter-group-name satc-pg16 --source user --query 'Parameters[].{Name:ParameterName,Value:ParameterValue}' --output table
  title "DynamoDB tables"
  for t in satc-catalogue satc-inventory; do
    aws dynamodb describe-table --table-name $t --query '{Table:Table.TableName,Keys:Table.KeySchema,Billing:Table.BillingModeSummary.BillingMode,Items:Table.ItemCount,Encryption:Table.SSEDescription.SSEType}' --output json
    aws dynamodb describe-continuous-backups --table-name $t --query '{PITR:ContinuousBackupsDescription.PointInTimeRecoveryDescription.PointInTimeRecoveryStatus}' --output text | sed "s/^/  $t PITR: /"
  done
  title "ElastiCache Redis"
  aws elasticache describe-replication-groups --replication-group-id satc-redis --query 'ReplicationGroups[0].{Id:ReplicationGroupId,Node:CacheNodeType,TLS:TransitEncryptionEnabled,AtRest:AtRestEncryptionEnabled,Status:Status}' --output table 2>/dev/null || echo "  (cache stack not deployed)"
  title "Secrets Manager"
  aws secretsmanager list-secrets --query "SecretList[?starts_with(Name,'satc/')].{Name:Name,KMS:KmsKeyId}" --output table
  title "Schema and indexes (via the app's /app/db endpoint)"
  CF=$(aws cloudformation describe-stacks --stack-name satc-app --query "Stacks[0].Outputs[?OutputKey=='CloudFrontDomain'].OutputValue" --output text)
  curl -s "https://$CF/app/db" | python3 -m json.tool
}

network() {
  banner "NETWORKING (Deliverable 3A.4)"
  title "VPC"
  aws ec2 describe-vpcs --filters Name=tag:Name,Values=satc-vpc --query 'Vpcs[].{VPC:VpcId,CIDR:CidrBlock,State:State}' --output table
  title "Subnets"
  aws ec2 describe-subnets --filters Name=tag:Name,Values='satc-*' --query 'sort_by(Subnets,&CidrBlock)[].{Name:Tags[?Key==`Name`]|[0].Value,CIDR:CidrBlock,AZ:AvailabilityZone,PublicIP:MapPublicIpOnLaunch}' --output table
  title "Route tables"
  aws ec2 describe-route-tables --filters Name=tag:Name,Values='satc-*-rt' --query 'RouteTables[].{Table:Tags[?Key==`Name`]|[0].Value,Routes:Routes[].join(` -> `,[DestinationCidrBlock||DestinationPrefixListId,GatewayId||NatGatewayId])}' --output json
  title "Internet + NAT gateways, VPC endpoints"
  aws ec2 describe-nat-gateways --filter Name=tag:Name,Values=satc-nat --query 'NatGateways[].{NAT:NatGatewayId,State:State,Subnet:SubnetId,PublicIP:NatGatewayAddresses[0].PublicIp}' --output table
  aws ec2 describe-internet-gateways --filters Name=tag:Name,Values=satc-igw --query 'InternetGateways[].{IGW:InternetGatewayId,Attached:Attachments[0].State}' --output table
  aws ec2 describe-vpc-endpoints --filters Name=vpc-endpoint-type,Values=Gateway --query 'VpcEndpoints[].{Endpoint:VpcEndpointId,Service:ServiceName,State:State}' --output table
  title "Security groups (inbound)"
  for g in alb app lambda db cache; do
    echo "  satc-sg-$g:"
    aws ec2 describe-security-groups --filters Name=group-name,Values=satc-sg-$g --query 'SecurityGroups[0].IpPermissions[].{Proto:IpProtocol,From:FromPort,To:ToPort,CIDR:IpRanges[0].CidrIp,FromSG:join(`,`,UserIdGroupPairs[].GroupId)}' --output table
  done
  title "Data-tier network ACL"
  aws ec2 describe-network-acls --filters Name=tag:Name,Values=satc-data-nacl --query 'NetworkAcls[0].Entries[].{Rule:RuleNumber,Egress:Egress,Proto:Protocol,CIDR:CidrBlock,Action:RuleAction}' --output table
  title "VPC Flow Logs"
  aws ec2 describe-flow-logs --query 'FlowLogs[].{Id:FlowLogId,Traffic:TrafficType,Destination:LogGroupName,Status:FlowLogStatus}' --output table
}

security() {
  banner "SECURITY & COMPLIANCE (Deliverable 3A.5 / 4A)"
  for r in satc-EC2Role satc-LambdaRole satc-RDSRole; do
    title "IAM role $r"
    aws iam list-attached-role-policies --role-name $r --query 'AttachedPolicies[].PolicyName' --output text | tr '\t' '\n' | sed 's/^/  managed: /'
    for p in $(aws iam list-role-policies --role-name $r --query 'PolicyNames' --output text); do
      echo "  inline: $p"; aws iam get-role-policy --role-name $r --policy-name $p --query 'PolicyDocument.Statement[].{Sid:Sid,Actions:Action,Resource:Resource}' --output json
    done
  done
  title "KMS customer-managed key"
  K=$(aws kms describe-key --key-id alias/satc-data --query KeyMetadata.KeyId --output text)
  aws kms describe-key --key-id "$K" --query 'KeyMetadata.{Key:KeyId,Spec:KeySpec,State:KeyState,Manager:KeyManager}' --output table
  aws kms get-key-rotation-status --key-id "$K" --output table
  title "WAF web ACL rules and protected resources"
  WID=$(aws wafv2 list-web-acls --scope REGIONAL --query "WebACLs[?Name=='satc-waf'].Id" --output text)
  aws wafv2 get-web-acl --scope REGIONAL --name satc-waf --id "$WID" --query 'WebACL.Rules[].{Priority:Priority,Rule:Name,Action:keys(Action||OverrideAction)[0],Managed:Statement.ManagedRuleGroupStatement.Name,RateLimit:Statement.RateBasedStatement.Limit}' --output table
  WARN=$(aws wafv2 list-web-acls --scope REGIONAL --query "WebACLs[?Name=='satc-waf'].ARN" --output text)
  for t in APPLICATION_LOAD_BALANCER API_GATEWAY; do aws wafv2 list-resources-for-web-acl --web-acl-arn "$WARN" --resource-type $t --query 'ResourceArns' --output text | sed "s/^/  protects ($t): /"; done
  title "CloudTrail"
  aws cloudtrail describe-trails --trail-name-list satc-audit-trail --query 'trailList[0].{Trail:Name,LogValidation:LogFileValidationEnabled,KMS:KmsKeyId,Bucket:S3BucketName}' --output table
  aws cloudtrail get-trail-status --name satc-audit-trail --query '{Logging:IsLogging,LastDelivery:LatestDeliveryTime}' --output table
  title "AWS Config rule compliance"
  aws configservice describe-compliance-by-config-rule --query 'ComplianceByConfigRules[].{Rule:ConfigRuleName,Compliance:Compliance.ComplianceType}' --output table
}

monitoring() {
  banner "MONITORING & LOGGING (Deliverable 3A.6 / 4B)"
  title "CloudWatch alarms"
  aws cloudwatch describe-alarms --query 'MetricAlarms[].{Alarm:AlarmName,Metric:MetricName||`metric-math`,Threshold:Threshold,State:StateValue}' --output table
  title "Dashboards"
  aws cloudwatch list-dashboards --query 'DashboardEntries[].DashboardName' --output text
  title "Custom metrics"
  for ns in SATC/App SATC/Orders CWAgent; do aws cloudwatch list-metrics --namespace $ns --query 'Metrics[].MetricName' --output text | tr '\t' '\n' | sort -u | tr '\n' ' ' | sed "s|^|  $ns: |"; echo; done
  title "Log groups"
  aws logs describe-log-groups --query "logGroups[?contains(logGroupName,'satc')].{LogGroup:logGroupName,RetentionDays:retentionInDays,StoredMB:storedBytes}" --output table
  title "Logs Insights saved queries"
  aws logs describe-query-definitions --query-definition-name-prefix SATC --query 'queryDefinitions[].name' --output text | tr '\t' '\n' | sed 's/^/  /'
  title "SNS alert subscription"
  aws sns list-subscriptions-by-topic --topic-arn arn:aws:sns:$REGION:$ACCT:satc-alerts --query 'Subscriptions[].{Protocol:Protocol,Endpoint:Endpoint,Status:SubscriptionArn}' --output table
  title "X-Ray group"
  aws xray get-groups --query "Groups[?GroupName=='satc-faults'].{Group:GroupName,Filter:FilterExpression}" --output table
}

iac() {
  banner "INFRASTRUCTURE AS CODE (Deliverable 3B)"
  title "CloudFormation stacks"
  aws cloudformation list-stacks --stack-status-filter CREATE_COMPLETE UPDATE_COMPLETE --query "StackSummaries[?starts_with(StackName,'satc-')].{Stack:StackName,Status:StackStatus,Created:CreationTime}" --output table
  title "Resources per stack"
  for s in $(aws cloudformation list-stacks --stack-status-filter CREATE_COMPLETE UPDATE_COMPLETE --query "StackSummaries[?starts_with(StackName,'satc-')].StackName" --output text); do
    printf "  %-18s %3s resources\n" "$s" "$(aws cloudformation list-stack-resources --stack-name $s --query 'length(StackResourceSummaries)' --output text)"
  done
  title "Cross-stack exports"
  aws cloudformation list-exports --query "Exports[?starts_with(Name,'satc-')].{Export:Name,Value:Value}" --output table
}

case "${1:-}" in
  compute|storage|database|network|security|monitoring|iac) "$1" ;;
  *) echo "usage: $0 compute|storage|database|network|security|monitoring|iac" ;;
esac
