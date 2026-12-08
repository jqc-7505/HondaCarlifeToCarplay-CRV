#!/bin/bash
# Builds the device slice and packs a Payload/ IPA that any signer can take.
#
#   ./scripts/package_ipa.sh
#
# Output: build/XingGeCarLife-<version>-unsigned.ipa
set -euo pipefail

cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang"
DERIVED="${DERIVED:-/tmp/xingge-ipa}"
CONFIG="${CONFIG:-Release}"

echo "== generating project =="
python3 scripts/make_xcodeproj.py

echo "== building for device =="
xcodebuild -project XingGeCarLife.xcodeproj -scheme XingGeCarLife \
  -sdk iphoneos -configuration "$CONFIG" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  build 2>&1 | tail -5

APP="$DERIVED/Build/Products/${CONFIG}-iphoneos/XingGeCarLife.app"
[ -d "$APP" ] || { echo "build product missing: $APP" >&2; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Info.plist")
OUT="build/XingGeCarLife-${VERSION}-unsigned.ipa"

rm -rf build/Payload
mkdir -p build/Payload
cp -R "$APP" build/Payload/
rm -f "$OUT"
ditto -c -k --norsrc --keepParent build/Payload "$OUT"

echo
echo "IPA=$PWD/$OUT"
ls -lh "$OUT"
unzip -l "$OUT" | sed -n '1,12p'
