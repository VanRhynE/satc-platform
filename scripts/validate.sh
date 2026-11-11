#!/bin/bash
# ValidateService: health check - CodeDeploy rolls back automatically if this fails
for i in $(seq 1 20); do
  if curl -fsS http://localhost/app/health | grep -q '"status":"ok"'; then
    echo "Health check passed on attempt $i"; exit 0
  fi
  sleep 3
done
echo "Health check FAILED"; journalctl -u satc-app --no-pager -n 50; exit 1
