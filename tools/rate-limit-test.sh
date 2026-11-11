#!/bin/bash
# Fires requests until the WAF rate-based rule (2000 req / 5 min / IP) blocks this IP.
CF="https://$(aws cloudformation describe-stacks --stack-name satc-app --query "Stacks[0].Outputs[?OutputKey=='CloudFrontDomain'].OutputValue" --output text)"
echo "Sending up to 3000 requests to $CF/app/health (passes through CloudFront -> ALB -> WAF) ..."
for i in $(seq 1 3000); do
  c=$(curl -s -o /dev/null -w '%{http_code}' "$CF/app/health")
  if [ "$c" = "403" ]; then echo "BLOCKED by WAF rate limit after $i requests (HTTP 403) at $(date +%T)"; exit 0; fi
  [ $((i % 250)) -eq 0 ] && echo "  $i requests, still $c"
done
echo "Not blocked yet - WAF evaluates rate every ~30 s; wait 1 minute and run again."
