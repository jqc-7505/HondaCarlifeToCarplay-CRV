#!/bin/bash
# Executes the actual production receiver and RTSP path, not a duplicate of the startup policy.
# SOURCE_ROOT allows this same fixture to test a frozen baseline or rollback copy.
set -euo pipefail
cd "$(dirname "$0")/.."
FIXTURE_ROOT="$PWD"
SOURCE_ROOT="${SOURCE_ROOT:-$PWD}"
export SOURCE_ROOT
OUT="${TEST_OUT:-$PWD/.build/local-receiver-integration}"
mkdir -p "$OUT/clang"
export CLANG_MODULE_CACHE_PATH="$OUT/clang"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
xcrun clang -isysroot "$SDK" -arch arm64 -mmacosx-version-min=13.0 \
  -c "$SOURCE_ROOT/Sources/LocalCarPlay/Crypto/TDSCarKitCrypto.c" \
  -I "$SOURCE_ROOT/Sources/LocalCarPlay/Crypto" -o "$OUT/crypto.o"
swiftc -sdk "$SDK" -target arm64-apple-macosx13.0 \
  -import-objc-header "$SOURCE_ROOT/Sources/LocalCarPlay/Crypto/TDSCarKitCrypto.h" \
  "$SOURCE_ROOT"/Sources/CarLifeKit/*.swift \
  "$SOURCE_ROOT"/Sources/LocalCarPlay/Core/*.swift \
  "$SOURCE_ROOT"/Sources/LocalCarPlay/Core/BigInt/*.swift \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Engine/CarPlayControls.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Engine/CarPlayInfo.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Engine/DisplayViewArea.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Engine/CarPlayAudio.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Engine/CarPlayMediaSession.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/Engine/MediaSockets.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/ReceiverConfiguration.swift" \
  "$SOURCE_ROOT/Sources/LocalCarPlay/LocalNativeReceiver.swift" \
  "$FIXTURE_ROOT/Tests/LocalReceiverIntegration/MemoryCredentials.swift" \
  "$FIXTURE_ROOT/Tests/LocalReceiverIntegration/main.swift" \
  "$OUT/crypto.o" -o "$OUT/LocalReceiverIntegration"
"$OUT/LocalReceiverIntegration"
