#!/bin/bash
set -euo pipefail
# AfterInstall: fix ownership, record version, refresh systemd
chown -R satc:satc /opt/satc/app
if [ -f /opt/satc/app/VERSION ]; then
  sed -i "s/^APP_VERSION=.*/APP_VERSION=$(cat /opt/satc/app/VERSION)/" /etc/satc/app.env
fi
systemctl daemon-reload
