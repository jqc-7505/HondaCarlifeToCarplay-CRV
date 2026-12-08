#!/bin/bash
# Signs an already-built .app with a development identity that is already in this Mac's
# login keychain, using the wildcard development profile that already covers the connected
# iPhone. No Apple ID login, no developer portal, no PLA prompt.
#
#   ./scripts/sign_local.sh              # sign build/signed/XingGeCarLife.app and install it
#   ./scripts/sign_local.sh --check      # print device / profile / identity, change nothing
#   ./scripts/sign_local.sh --ipa        # sign and leave build/XingGeCarLife-<v>-signed.ipa
#
# Build first with ./scripts/package_ipa.sh, then copy the .app to build/signed/.
set -euo pipefail

cd "$(dirname "$0")/.."
MODE="${1:-install}"
APP="${APP:-build/signed/XingGeCarLife.app}"
[ -d "$APP" ] || { echo "找不到 $APP，先跑 ./scripts/package_ipa.sh 再把 .app 放到 build/signed/" >&2; exit 1; }
BUNDLE="${BUNDLE_ID:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")}"

# The USB serial number of an iPhone is its UDID without the dash. A phone that is paired over
# Wi-Fi has no USB serial, so fall back to the CoreDevice hostname, whose prefix is the same UDID.
if [ -z "${DEVICE_UDID:-}" ]; then
  SERIAL=$(system_profiler SPUSBDataType 2>/dev/null \
    | awk '/iPhone:/{found=1} found && /Serial Number:/{print $3; exit}')
  if [ -n "${SERIAL:-}" ]; then
    DEVICE_UDID="${SERIAL:0:8}-${SERIAL:8}"
  else
    # The hostname column is the only field shaped like a UDID, so pick it by pattern rather
    # than by position: the column count changes with the model name.
    DEVICE_UDID=$(xcrun devicectl list devices 2>/dev/null \
      | awk '$0 ~ /available \(paired\)|connected/ && $0 !~ /unavailable/ {for (i = 1; i <= NF; i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}/) {print $i; exit}}' \
      | sed 's/\.coredevice\.local//')
  fi
  [ -n "${DEVICE_UDID:-}" ] || { echo "没检测到 iPhone，插上数据线并点「信任」" >&2; exit 1; }
fi
echo "device : $DEVICE_UDID"

PROFILE=$(python3 - "$DEVICE_UDID" <<'PY'
import glob, plistlib, os, sys, datetime
udid = sys.argv[1]
roots = [
    os.path.expanduser("~/Library/Developer/Xcode/UserData/Provisioning Profiles"),
    os.path.expanduser("~/Library/MobileDevice/Provisioning Profiles"),
]
best = None
for root in roots:
    for path in glob.glob(os.path.join(root, "*.mobileprovision")):
        raw = open(path, "rb").read()
        start, end = raw.find(b"<?xml"), raw.find(b"</plist>")
        if start < 0 or end < 0:
            continue
        try:
            pl = plistlib.loads(raw[start:end + 8])
        except Exception:
            continue
        expires = pl.get("ExpirationDate")
        if not expires or expires < datetime.datetime.now(expires.tzinfo):
            continue
        if udid not in (pl.get("ProvisionedDevices") or []):
            continue
        appid = (pl.get("Entitlements") or {}).get("application-identifier", "")
        if not appid.endswith(".*"):
            continue
        if best is None or expires > best[0]:
            best = (expires, path)
print(best[1] if best else "")
PY
)
[ -n "$PROFILE" ] || { echo "没有找到包含 ${DEVICE_UDID}、未过期、通配 App ID 的描述文件" >&2; exit 1; }
echo "profile: $PROFILE"

IDENTITY=$(python3 - "$PROFILE" <<'PY'
import plistlib, subprocess, sys, hashlib
raw = open(sys.argv[1], "rb").read()
pl = plistlib.loads(raw[raw.find(b"<?xml"):raw.find(b"</plist>") + 8])
wanted = {hashlib.sha1(cert).hexdigest().upper() for cert in pl.get("DeveloperCertificates", [])}
out = subprocess.run(["security", "find-identity", "-v", "-p", "codesigning"],
                     capture_output=True, text=True).stdout
for line in out.splitlines():
    fields = line.split()
    if len(fields) >= 2 and fields[1].upper() in wanted:
        print(fields[1])
        break
PY
)
[ -n "$IDENTITY" ] || { echo "描述文件里的证书没有配对私钥，换一份描述文件或在 Xcode 里重签一张证书" >&2; exit 1; }
echo "identity: $IDENTITY"

if [ "$MODE" = "--check" ]; then
  echo "ready"
  exit 0
fi

mkdir -p build/signed
python3 - "$PROFILE" "$BUNDLE" > build/signed/entitlements.plist <<'PY'
import plistlib, sys
raw = open(sys.argv[1], "rb").read()
pl = plistlib.loads(raw[raw.find(b"<?xml"):raw.find(b"</plist>") + 8])
entitlements = dict(pl.get("Entitlements") or {})
team = entitlements.get("application-identifier", "").split(".")[0]
entitlements["application-identifier"] = team + "." + sys.argv[2]
entitlements.setdefault("com.apple.developer.team-identifier", team)
plistlib.dump(entitlements, sys.stdout.buffer)
PY

cp "$PROFILE" "$APP/embedded.mobileprovision"
codesign -f -s "$IDENTITY" --entitlements build/signed/entitlements.plist --timestamp=none "$APP"
codesign -v --strict "$APP"
echo "signed : $APP"

if [ "$MODE" = "--ipa" ]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Info.plist")
  OUT="build/XingGeCarLife-${VERSION}-signed.ipa"
  rm -rf build/Payload && mkdir -p build/Payload
  cp -R "$APP" build/Payload/
  rm -f "$OUT"
  ditto -c -k --norsrc --keepParent build/Payload "$OUT"
  echo "IPA    : $PWD/$OUT"
  exit 0
fi

xcrun devicectl device install app --device "$DEVICE_UDID" "$APP"
