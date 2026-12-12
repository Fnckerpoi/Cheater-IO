#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
xcrun --sdk iphoneos swiftc -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios16.0 \
    -parse-as-library -emit-library -emit-objc-header -emit-objc-header-path build/TurboAssistant-Swift.h \
    -module-name TurboAssistant -O -Xlinker -install_name -Xlinker @rpath/libTurboAssistant.dylib \
    Sources/TurboAssistant/*.swift -o build/libTurboAssistant.dylib
file build/libTurboAssistant.dylib
