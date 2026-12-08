#!/bin/bash
# Streams the iPhone syslog and keeps only accessory / CarLife lines.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
/opt/homebrew/bin/idevicesyslog 2>/dev/null \
  | /usr/bin/grep -iE "accessory|accessories|EAAccessory|EASession|iAP2|ExternalAccessory|CarLife|Honda|Baidu" \
  > "$ROOT/build/accessory-live.log"
