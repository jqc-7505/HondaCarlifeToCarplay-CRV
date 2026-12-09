#!/bin/bash
# Host protocol/cryptography tests preserved from CarWithin, plus bundled identity validation.
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang"
OUT="$PWD/.build/local-carplay"; mkdir -p "$OUT"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
# CI portability (CR-V fork): use the runner's native architecture.
HOST_ARCH="${CARLIFE_HOST_ARCH:-$(uname -m)}"
TEST_LIB="$(xcode-select -p)/Platforms/MacOSX.platform/Developer/usr/lib"
FRAMEWORKS="$(xcode-select -p)/Platforms/MacOSX.platform/Developer/Library/Frameworks"
xcrun clang -isysroot "$SDK" -arch "$HOST_ARCH" -mmacosx-version-min=13.0 -c Sources/LocalCarPlay/Crypto/TDSCarKitCrypto.c \
  -I Sources/LocalCarPlay/Crypto -o "$OUT/crypto.o"

# Navigation.swift and Proto.swift are pure Foundation and self-contained, so the route guidance
# bridge can be tested on the host without pulling in AVFoundation, VideoToolbox or Network.
swiftc -emit-library -emit-module -enable-testing -module-name CarLifeNavi \
  -sdk "$SDK" -target "$HOST_ARCH-apple-macosx13.0" \
  -o "$OUT/libCarLifeNavi.dylib" Sources/CarLifeKit/Navigation.swift Sources/CarLifeKit/Proto.swift

swiftc -emit-library -emit-module -enable-testing -module-name LocalCarPlayCore -D SWIFT_PACKAGE \
  -sdk "$SDK" -target "$HOST_ARCH-apple-macosx13.0" -I Sources/LocalCarPlay/Crypto \
  -I "$OUT" -L "$OUT" -lCarLifeNavi \
  -o "$OUT/libLocalCarPlayCore.dylib" Sources/LocalCarPlay/Core/*.swift \
  Sources/LocalCarPlay/Core/BigInt/*.swift Sources/LocalCarPlay/Engine/RouteGuidanceBridge.swift \
  Sources/LocalCarPlay/Engine/PreviewFrameGate.swift \
  "$OUT/crypto.o"
swiftc -sdk "$SDK" -target "$HOST_ARCH-apple-macosx13.0" -I "$OUT" -I Sources/LocalCarPlay/Crypto \
  -L "$OUT" -lLocalCarPlayCore -lCarLifeNavi -I "$TEST_LIB" -L "$TEST_LIB" -lXCTestSwiftSupport -F "$FRAMEWORKS" -framework XCTest \
  -Xlinker -rpath -Xlinker "$OUT" -Xlinker -rpath -Xlinker "$FRAMEWORKS" -Xlinker -rpath -Xlinker "$TEST_LIB" \
  Tests/LocalCarPlayTests/*.swift -o "$OUT/LocalCarPlayTests"
"$OUT/LocalCarPlayTests" "$@"
