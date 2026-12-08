#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang"
# Run run_tests.sh first; it builds the testable CarLifeKit library.
SDK="$(xcrun --show-sdk-path --sdk macosx)"
swiftc -sdk "$SDK" -target arm64-apple-macosx13.0 -I .build -L .build -lCarLifeKit \
  -Xlinker -rpath -Xlinker "$PWD/.build" Tests/TransportIntegration/main.swift -o .build/TransportIntegration
.build/TransportIntegration
