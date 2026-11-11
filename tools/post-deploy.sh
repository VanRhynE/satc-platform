#!/bin/bash
export AWS_PAGER=""
# SATC - after the stacks are up: seed DynamoDB, upload the PWA to S3, create a Cognito test user.
set -euo pipefail
cd "$(dirname "$0")/.."
out() { aws cloudformation describe-stacks --stack-name "$1" --query "Stacks[0].Outputs[?OutputKey=='$2'].OutputValue" --output text; }

echo "==> Seeding DynamoDB catalogue and inventory"
aws dynamodb batch-write-item --request-items file://seed/catalogue.json --output text
aws dynamodb batch-write-item --request-items file://seed/inventory.json --output text

SITE=$(out satc-app SiteBucketName)
echo "==> Uploading PWA to s3://$SITE"
aws s3 cp frontend/ "s3://$SITE/" --recursive --cache-control "max-age=300"

POOL=$(out satc-app UserPoolId); CLIENT=$(out satc-app UserPoolClientId)
TEST_EMAIL="tester@satc-demo.example"; TEST_PW='Satc!Demo-2026x'
echo "==> Creating Cognito test user $TEST_EMAIL"
aws cognito-idp sign-up --client-id "$CLIENT" --username "$TEST_EMAIL" --password "$TEST_PW" \
  --user-attributes Name=email,Value="$TEST_EMAIL" >/dev/null 2>&1 || echo "   (user already exists)"
aws cognito-idp admin-confirm-sign-up --user-pool-id "$POOL" --username "$TEST_EMAIL" 2>/dev/null || true
aws cognito-idp admin-update-user-attributes --user-pool-id "$POOL" --username "$TEST_EMAIL" --user-attributes Name=email_verified,Value=true
aws cognito-idp admin-add-user-to-group --user-pool-id "$POOL" --username "$TEST_EMAIL" --group-name customers

CF=$(out satc-app CloudFrontDomain)
echo "==> Invalidating CloudFront cache"
aws cloudfront create-invalidation --distribution-id "$(out satc-app DistributionId)" --paths "/*" --query 'Invalidation.Id' --output text
cat <<MSG

============================================================
 Website:        https://$CF
 Test user:      $TEST_EMAIL  /  $TEST_PW
 Dashboard:      $(out satc-monitoring DashboardUrl 2>/dev/null || echo "deploy monitoring stack")
 Next:           ./tools/functional-tests.sh
============================================================
MSG
