#!/bin/bash
# Prints a Cognito ID token for the test user (used as the Authorization header for POST /api/orders)
set -euo pipefail
CLIENT=$(aws cloudformation describe-stacks --stack-name satc-app --query "Stacks[0].Outputs[?OutputKey=='UserPoolClientId'].OutputValue" --output text)
aws cognito-idp initiate-auth --client-id "$CLIENT" --auth-flow USER_PASSWORD_AUTH \
  --auth-parameters USERNAME=tester@satc-demo.example,PASSWORD='Satc!Demo-2026x' \
  --query 'AuthenticationResult.IdToken' --output text
