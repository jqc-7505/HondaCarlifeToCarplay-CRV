#!/bin/bash
# Builds CarLifeKit and runs the protocol test suite on the host.
set -euo pipefail

cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang"
mkdir -p .cache/clang .build

SDK="$(xcrun --show-sdk-path --sdk macosx)"
TARGET="arm64-apple-macosx13.0"

echo "== building CarLifeKit =="
swiftc -emit-library -emit-module -module-name CarLifeKit -enable-testing \
  -sdk "$SDK" -target "$TARGET" -o .build/libCarLifeKit.dylib \
  Sources/CarLifeKit/*.swift

echo "== building tests =="
swiftc -emit-executable -sdk "$SDK" -target "$TARGET" \
  -I .build -L .build -lCarLifeKit \
  -Xlinker -rpath -Xlinker "$PWD/.build" \
  -o .build/CarLifeKitTests Tests/CarLifeKitTests/*.swift

echo "== running tests =="
./.build/CarLifeKitTests
