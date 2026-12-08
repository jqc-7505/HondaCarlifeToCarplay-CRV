#!/bin/bash
# Needs CoreSimulator + VideoToolbox. SOURCE_ROOT tests the SAME UIKit fixture on old/new code.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
SOURCE_ROOT="${SOURCE_ROOT:-$ROOT}"
OUT="${TEST_OUT:-$ROOT/.build/preview-continuity}"
SIM="${SIM_DEVICE:-BE1E2470-5689-436D-8D07-FFF4D5D97724}"
BUNDLE="com.xingge.carlife.previewfixture"
mkdir -p "$OUT/clang" "$OUT/PreviewFixture.app"
export CLANG_MODULE_CACHE_PATH="$OUT/clang"
MACSDK="$(xcrun --sdk macosx --show-sdk-path)"
swiftc -sdk "$MACSDK" -target arm64-apple-macosx13.0 \
  "$SOURCE_ROOT/Sources/CarLifeKit/VideoEncoder.swift" "$SOURCE_ROOT/Sources/CarLifeKit/NalUnit.swift" \
  "$ROOT/Tests/PreviewContinuity/GenerateFrames.swift" -o "$OUT/GenerateFrames"
"$OUT/GenerateFrames" "$OUT/PreviewFixture.app"
SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
swiftc -sdk "$SDK" -target arm64-apple-ios17.4-simulator \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Core/Binary.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Core/Localization.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Core/AnnexB.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Core/VideoCodec.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Engine/CarPlayControls.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Engine/H264Surface.swift" \
  "$ROOT/Tests/PreviewContinuity/AppMain.swift" -o "$OUT/PreviewFixture.app/PreviewFixture"
python3 - "$OUT/PreviewFixture.app/Info.plist" "$BUNDLE" <<'PY'
import plistlib,sys
with open(sys.argv[1],'wb') as f:
 plistlib.dump({'CFBundleIdentifier':sys.argv[2],'CFBundleExecutable':'PreviewFixture','CFBundleName':'Preview Fixture',
 'CFBundlePackageType':'APPL','CFBundleVersion':'1','CFBundleShortVersionString':'1.0',
 'MinimumOSVersion':'17.4','LSRequiresIPhoneOS':True,'UILaunchScreen':{},'UIDeviceFamily':[1]},f)
PY
codesign --force --sign - "$OUT/PreviewFixture.app" >/dev/null 2>&1
STATE="$(xcrun simctl list devices available --json | python3 -c 'import json,sys;d=json.load(sys.stdin);print(next(v["state"] for a in d["devices"].values() for v in a if v["udid"]==sys.argv[1]))' "$SIM")"
if [ "$STATE" != Booted ]; then xcrun simctl boot "$SIM"; fi
xcrun simctl bootstatus "$SIM" -b > "$OUT/boot.log" 2>&1
xcrun simctl terminate "$SIM" "$BUNDLE" >/dev/null 2>&1 || true
xcrun simctl install "$SIM" "$OUT/PreviewFixture.app"
DATA="$(xcrun simctl get_app_container "$SIM" "$BUNDLE" data)"
if [ -f "$DATA/Documents/result.json" ]; then mv "$DATA/Documents/result.json" "$OUT/previous-result.json"; fi
xcrun simctl launch "$SIM" "$BUNDLE" > "$OUT/launch.log"
python3 - "$DATA/Documents" "$OUT" <<'PY'
from pathlib import Path
import sys,time,json,shutil
data,out=map(Path,sys.argv[1:]);deadline=time.monotonic()+30;p=data/'result.json'
while not p.exists() and time.monotonic()<deadline:time.sleep(.1)
if not p.exists():print('PREVIEW_CONTINUITY: FIXTURE_TIMEOUT');sys.exit(2)
r=json.loads(p.read_text());shutil.copy2(p,out/'result.json')
for path in data.glob('0*.png'):shutil.copy2(path,out/path.name)
for line in r['checks']:print(line)
if r['note']:print(r['note'])
print('RESULT: PREVIEW CONTINUITY '+('PASSED' if r['exit_status']==0 else 'FAILED'))
sys.exit(r['exit_status'])
PY
