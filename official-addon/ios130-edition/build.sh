#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
variant=standard
out=build
case "${CHEATER_BUILD_OTA586:-0}" in
    0) ;;
    1) variant=ota586; out=build/ota586 ;;
    *) echo "CHEATER_BUILD_OTA586 must be 0 or 1" >&2; exit 2 ;;
esac
mkdir -p "$out"
lock="$out/.building-$variant"
mkdir "$lock" || { echo "Build already active or interrupted: $lock" >&2; exit 1; }
trap 'rmdir "$lock"' EXIT
work=$(mktemp -d "$out/.${variant}.XXXXXXXX")
trap 'rm -rf -- "${work:?}"; rmdir "$lock"' EXIT
sdk="${IPHONEOS_SDK:-$(xcrun --sdk iphoneos --show-sdk-path)}"
target=arm64-apple-ios16.0
sources=(Sources/TurboAssistant/*.swift)
if [[ "${CHEATER_BUILD_DASHBOARD_PROVIDER:-0}" == 1 ]]; then
    sources+=(-D R3_DASHBOARD_PROVIDER)
fi
if [[ "${CHEATER_BUILD_SENSOR_ACTIVITY:-0}" == 1 ]]; then
    sources+=(-D R3_SENSOR_ACTIVITY ../../firmware-research/cheater-586-bridge/live-activity/ActivityState.swift)
fi
if [[ "${CHEATER_BUILD_RADIO_CHECK:-0}" == 1 ]]; then
    sources+=(-D R3_RADIO_CHECK Integration/RadioBaseline.swift ../../firmware-research/cheater-586-bridge/live-activity/ScanTrial.swift)
fi
if [[ "${CHEATER_BUILD_R3_CHECK:-0}" == 1 ]]; then
    sources+=(-D R3_DEVICE_CHECK Integration/RevocationCheck.swift)
fi
objc_sources=(../ios107-edition/SubtitleHUDCore.m Embedded/Lens523.m Embedded/Entry523.m
    Embedded/ExperimentalOTA586.m Embedded/ExperimentalOTAFlash586.m Embedded/ExperimentalOTAFeed586.m
    Embedded/DashboardTransport586.m)
objc_flags=(-I"$work" -I../ios107-edition -IEmbedded)
if [[ "$variant" == ota586 ]]; then
    sources+=(-D CHEATER_OTA586)
    objc_flags+=(-DCHEATER_OTA586=1 -DCHEATER_OTA586_FLASH=1 -DCHEATER_OTA586_FEED=1)
fi
swiftc -sdk "$sdk" -target "$target" -parse-as-library -whole-module-optimization -O \
    -emit-object -emit-objc-header -emit-objc-header-path "$work/TurboAssistant-Swift.h" \
    -import-objc-header Embedded/OTA586Bridge.h \
    -module-name TurboAssistant "${sources[@]}" -o "$work/TurboAssistant.o"
link_library() {
    local name="$1"
    shift
    if [[ -n "${IOS_LINK_STUBS:-}" ]]; then
        # CLT with an external SDK. Only import tables are used at link time.
        clang -dynamiclib -target "$target" -isysroot "$sdk" -L"$IOS_LINK_STUBS" -F"$IOS_LINK_STUBS" \
            -L"$sdk/usr/lib/swift" -framework SwiftUI -Wl,-dead_strip_dylibs,-install_name,"@rpath/$name",-no_adhoc_codesign \
            "$work/TurboAssistant.o" "$@" -o "$work/$name"
    else
        swiftc -sdk "$sdk" -target "$target" -emit-library -Xlinker -install_name -Xlinker "@rpath/$name" \
            -Xlinker -no_adhoc_codesign "$work/TurboAssistant.o" "$@" -o "$work/$name"
    fi
    file "$work/$name"
}
if [[ "$variant" == standard ]]; then
    link_library libTurboAssistant.dylib -Xlinker -undefined -Xlinker dynamic_lookup
fi
objects=()
for source in "${objc_sources[@]}"; do
    object="$work/$(basename "$source" .m).o"
    clang -target "$target" -isysroot "$sdk" -fobjc-arc -O2 "${objc_flags[@]}" -c "$source" -o "$object"
    objects+=("$object")
done
link_library TurboIOPrivateAddon.dylib "${objects[@]}"
xcrun nm -gjU "$work/TurboIOPrivateAddon.dylib" > "$work/symbols"
actual=$(awk '
    $0 == "_TIOOTA586StandardBuild"     { standard++ }
    $0 == "_TIOOTA586ExperimentalBuild" { experimental++ }
    END {
        if (standard == 1 && !experimental) print "standard"
        else if (experimental == 1 && !standard) print "ota586"
        else print "unknown"
    }
' "$work/symbols")
[[ "$actual" == "$variant" ]] || { echo "Unexpected addon variant: $actual" >&2; exit 1; }
python3 -I -B publish_build.py "$work" "$out" "$variant"
printf "Built %s: %s/TurboIOPrivateAddon.dylib\n" "$variant" "$out"
