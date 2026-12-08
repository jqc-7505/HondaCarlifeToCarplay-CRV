#!/bin/bash
# Signs and installs XingGeCarLife with a free Apple ID.
#
# A free Apple ID gets a 7-day development profile and no optional capability:
# no Hotspot Configuration, no multicast. The app is built for exactly that, so
# the only thing missing is a certificate in the Keychain.
#
#   ./scripts/sign_free.command            # build, sign, install to the plugged-in iPhone
#   ./scripts/sign_free.command --ipa      # build, sign, leave a .ipa in build/
#   ./scripts/sign_free.command --check    # report what is missing, change nothing
set -euo pipefail

cd "$(dirname "$0")/.."
MODE="${1:-install}"
TEAM="${DEVELOPMENT_TEAM:-}"
BUNDLE="${BUNDLE_ID:-com.xingge.carlife.probe}"
DERIVED="${DERIVED:-/tmp/xingge-free}"

echo "== Xcode =="
if ! xcodebuild -version >/dev/null 2>&1; then
  echo "找不到 Xcode。先装 Xcode，并执行 sudo xcode-select -s /Applications/Xcode.app" >&2
  exit 2
fi
xcodebuild -version | head -2

echo
echo "== 钥匙串里的签名身份 =="
IDENTITIES=$(security find-identity -v -p codesigning 2>/dev/null | grep -E '^ *[0-9]+\)' || true)
if [ -z "$IDENTITIES" ]; then
  cat <<'EOF'
没有找到代码签名证书。免费账号按这个顺序做一次：

  1. Xcode → Settings → Accounts → 左下角 + → Apple ID → 登录你的免费账号
  2. 选中列表里的 Personal Team → Manage Certificates… → 左下角 + → Apple Development
  3. 回到这里重跑

如果第 2 步报 "Unable to process request - PLA Update available"：
  这是 Apple 开发者协议更新，必须在网页同意一次（developer.apple.com/account），
  Xcode 里点不掉。同意后回 Xcode 重试，证书就能签发。
EOF
  exit 3
fi
echo "$IDENTITIES"

if [ "$MODE" = "--check" ]; then
  echo
  echo "证书就绪。接上 iPhone 后跑：./scripts/sign_free.command"
  exit 0
fi

if [ -z "$TEAM" ]; then
  echo
  echo "在 Xcode → Settings → Accounts 里，Personal Team 后面括号里的 10 位就是 Team ID。"
  read -r -p "Team ID: " TEAM
fi
if [ -z "$TEAM" ]; then
  echo "Team ID 不能为空" >&2
  exit 2
fi

echo
echo "== 生成工程 =="
DEVELOPMENT_TEAM="$TEAM" BUNDLE_ID="$BUNDLE" python3 scripts/make_xcodeproj.py

echo "== 构建并自动申请描述文件（免费账号 7 天） =="
set +e
LOG=$(mktemp -t xingge-build)
xcodebuild -project XingGeCarLife.xcodeproj -scheme XingGeCarLife \
  -configuration Debug -sdk iphoneos -derivedDataPath "$DERIVED" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$TEAM" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE" \
  build >"$LOG" 2>&1
STATUS=$?
set -e
tail -20 "$LOG"
if [ $STATUS -ne 0 ]; then
  echo
  if grep -q "PLA Update" "$LOG"; then
    cat <<'EOF'
构建失败：PLA Update available。
Apple 开发者协议更新了，Xcode 里点不掉，只能去 https://developer.apple.com/account
用这个 Apple ID 登录并同意一次。同意后回到这里重跑本脚本。
EOF
  else
    echo "构建失败，完整日志：$LOG"
  fi
  exit $STATUS
fi

APP="$DERIVED/Build/Products/Debug-iphoneos/XingGeCarLife.app"
[ -d "$APP" ] || { echo "构建产物缺失：$APP" >&2; exit 4; }
echo
echo "APP=$APP"
codesign -dv --verbose=2 "$APP" 2>&1 | head -8 || true
echo
security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null \
  | /usr/libexec/PlistBuddy -c "Print :ExpirationDate" /dev/stdin 2>/dev/null \
  || echo "（未嵌入描述文件，说明这次构建没走签名）"

if [ "$MODE" = "--ipa" ]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Info.plist")
  OUT="build/XingGeCarLife-${VERSION}-free-signed.ipa"
  rm -rf build/Payload && mkdir -p build/Payload
  cp -R "$APP" build/Payload/
  rm -f "$OUT"
  ditto -c -k --norsrc --keepParent build/Payload "$OUT"
  echo "IPA=$PWD/$OUT"
  exit 0
fi

echo "== 安装到已连接的 iPhone =="
UDID="${DEVICE_UDID:-}"
if [ -z "$UDID" ]; then
  xcrun devicectl list devices 2>/dev/null | tail -n +3 || true
  read -r -p "上面那列 Identifier（设备 UDID）: " UDID
fi
[ -n "$UDID" ] || { echo "UDID 不能为空" >&2; exit 2; }
xcrun devicectl device install app --device "$UDID" "$APP"
echo "完成。免费账号的描述文件 7 天后过期，到期重跑本脚本即可。"
