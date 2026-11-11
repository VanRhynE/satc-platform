#!/bin/bash
set -euo pipefail
systemctl enable satc-app.service
systemctl restart satc-app.service
