#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
sdk="${IPHONEOS_SDK:-$(xcrun --sdk iphoneos --show-sdk-path)}"
target=arm64-apple-ios16.0
swiftc -sdk "$sdk" -target "$target" -parse-as-library -whole-module-optimization -O \
    -emit-object -emit-objc-header -emit-objc-header-path build/TurboAssistant-Swift.h \
    -module-name TurboAssistant Sources/TurboAssistant/*.swift -o build/TurboAssistant.o
link_library() {
    local name="$1"
    shift
    if [[ -n "${IOS_LINK_STUBS:-}" ]]; then
        # CLT with an external SDK. Only import tables are used at link time.
        clang -dynamiclib -target "$target" -isysroot "$sdk" -L"$IOS_LINK_STUBS" -F"$IOS_LINK_STUBS" \
            -L"$sdk/usr/lib/swift" -framework SwiftUI -Wl,-dead_strip_dylibs,-install_name,"@rpath/$name",-no_adhoc_codesign \
            build/TurboAssistant.o "$@" -o "build/$name"
    else
        swiftc -sdk "$sdk" -target "$target" -emit-library -Xlinker -install_name -Xlinker "@rpath/$name" \
            -Xlinker -no_adhoc_codesign build/TurboAssistant.o "$@" -o "build/$name"
    fi
    file "build/$name"
}
link_library libTurboAssistant.dylib
for source in ../ios107-edition/SubtitleHUDCore.m Embedded/Lens523.m Embedded/Entry523.m; do
    clang -target "$target" -isysroot "$sdk" -fobjc-arc -O2 -Ibuild -I../ios107-edition \
        -c "$source" -o "build/$(basename "$source" .m).o"
done
link_library TurboIOPrivateAddon.dylib build/Entry523.o build/Lens523.o build/SubtitleHUDCore.o
