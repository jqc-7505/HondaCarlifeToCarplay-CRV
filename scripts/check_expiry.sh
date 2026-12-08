#!/bin/bash
# Reports how long the signature on a built or installed .app has left.
#
#   ./scripts/check_expiry.sh                       # build/signed/XingGeCarLife.app
#   ./scripts/check_expiry.sh /path/to/Some.app
set -euo pipefail

cd "$(dirname "$0")/.."
APP="${1:-${APP:-build/signed/XingGeCarLife.app}}"
[ -d "$APP" ] || { echo "usage: $0 [path/to/App.app]" >&2; exit 2; }

PROFILE="$APP/embedded.mobileprovision"
if [ ! -f "$PROFILE" ]; then
  echo "$APP 里没有 embedded.mobileprovision：这个包是未签名的，装不上" >&2
  exit 3
fi

python3 - "$PROFILE" <<'PY'
import datetime, plistlib, sys

raw = open(sys.argv[1], "rb").read()
start, end = raw.find(b"<?xml"), raw.find(b"</plist>")
if start < 0 or end < 0:
    sys.exit("描述文件解析失败")
profile = plistlib.loads(raw[start:end + 8])
expires = profile["ExpirationDate"]
now = datetime.datetime.now(expires.tzinfo)
days = (expires - now).days

print(f"profile : {profile.get('Name')}")
print(f"team    : {(profile.get('TeamIdentifier') or ['?'])[0]}")
print(f"devices : {len(profile.get('ProvisionedDevices') or [])}")
print(f"expires : {expires:%Y-%m-%d %H:%M}")
print(f"left    : {days} 天")

if days < 0:
    print("status  : 已过期，App 打不开。重跑 ./scripts/sign_local.sh 之前先续描述文件")
elif days < 30:
    print("status  : 30 天内到期，该续了")
else:
    print("status  : 正常")
PY
