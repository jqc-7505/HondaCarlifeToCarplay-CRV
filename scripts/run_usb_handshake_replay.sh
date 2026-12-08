#!/bin/bash
# Reuse this replay against a baseline or rolled-back library, not just the modified one.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="${1:-$HERE}"
SOURCE="$(cd "$SOURCE" && pwd -P)"
MODE="${2:-MODIFIED}"
export CLANG_MODULE_CACHE_PATH="$SOURCE/.cache/clang"
SDK="$(xcrun --show-sdk-path --sdk macosx)"
swiftc -sdk "$SDK" -target arm64-apple-macosx13.0 -I "$SOURCE/.build" -L "$SOURCE/.build" -lCarLifeKit \
  -Xlinker -rpath -Xlinker "$SOURCE/.build" "$HERE/Tests/USBHandshakeReplay/main.swift" \
  -o "$SOURCE/.build/USBHandshakeReplay"
# run_tests.sh emits a relative dylib install name (.build/libCarLifeKit.dylib).
# Execute from the selected source tree so BASELINE never resolves the modified dylib.
cd "$SOURCE"
"$SOURCE/.build/USBHandshakeReplay" "$MODE"
