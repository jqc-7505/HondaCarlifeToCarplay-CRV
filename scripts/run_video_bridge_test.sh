#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang"
OUT="$PWD/.build/video-bridge"; mkdir -p "$OUT"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
xcrun clang -isysroot "$SDK" -arch arm64 -mmacosx-version-min=13.0 \
  -c Sources/LocalCarPlay/Crypto/TDSCarKitCrypto.c -I Sources/LocalCarPlay/Crypto -o "$OUT/crypto.o"
swiftc -sdk "$SDK" -target arm64-apple-macosx13.0 \
  -import-objc-header Sources/LocalCarPlay/Crypto/TDSCarKitCrypto.h \
  Sources/CarLifeKit/*.swift Sources/LocalCarPlay/Core/*.swift Sources/LocalCarPlay/Core/BigInt/*.swift \
  Sources/LocalCarPlay/Engine/TailingH264Decoder.swift Sources/LocalCarPlay/CarPlayVideoBridge.swift \
  Tests/CarPlayHardwareBridge/main.swift "$OUT/crypto.o" -o "$OUT/VideoBridgeTest"
"$OUT/VideoBridgeTest"
