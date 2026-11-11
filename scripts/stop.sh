#!/bin/bash
# ApplicationStop: stop the running service (ignore if not installed yet)
systemctl stop satc-app.service || true
