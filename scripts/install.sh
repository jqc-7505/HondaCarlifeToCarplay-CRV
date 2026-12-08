#!/bin/bash
# Builds XingGeCarLife for a physical iPhone and installs it.
#
# Signing is the one step this script cannot do for you: it needs your own Apple
# identity, which only exists in your Keychain. Run with --build-only to get an
# unsigned .app and sign it with whatever tool you already use.
set -euo pipefail

cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang"
DERIVED="${DERIVED:-/tmp/xingge-device}"
MODE="${1:---build-only}"

echo "== generating project =="
python3 scripts/make_xcodeproj.py

echo "== building for device (arm64, Release) =="
xcodebuild -project XingGeCarLife.xcodeproj -scheme XingGeCarLife \
  -sdk iphoneos -configuration Release \
  -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO build 2>&1 | tail -3

APP="$DERIVED/Build/Products/Release-iphoneos/XingGeCarLife.app"
[ -d "$APP" ] || { echo "build product missing: $APP" >&2; exit 1; }
echo
echo "APP=$APP"
file "$APP/XingGeCarLife"

case "$MODE" in
  --build-only)
    echo
    echo "Unsigned build ready. Sign it with your own identity, for example:"
    echo "  AltStore / SideStore / Sideloadly: point them at an .ipa made from $APP"
    echo "  Xcode: open XingGeCarLife.xcodeproj, pick your team, Run"
    ;;
  --install)
    if ! command -v ios-deploy >/dev/null 2>&1; then
      echo "ios-deploy not found; brew install ios-deploy" >&2; exit 2
    fi
    echo "== installing with ios-deploy =="
    ios-deploy --bundle "$APP" --no-wifi --debug
    ;;
  *)
    echo "usage: install.sh [--build-only|--install]" >&2; exit 2
    ;;
esac
