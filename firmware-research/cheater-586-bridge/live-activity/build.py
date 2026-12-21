"""Build an isolated, unsigned iOS 26 Core Bluetooth comparison app, without installing it."""
import argparse
from pathlib import Path
import platform
import plistlib
import subprocess

HERE = Path(__file__).resolve().parent


def build(root, simulator):
    sdk = "iphonesimulator" if simulator else "iphoneos"
    arch = platform.machine() if simulator else "arm64"
    target = arch + "-apple-ios26.0" + ("-simulator" if simulator else "")
    sysroot = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True).strip()
    app = root / sdk / "ScanLab.app"
    widget = app / "PlugIns" / "ScanWidget.appex"
    widget.mkdir(parents=True, exist_ok=False)
    base = "com.duriea.CheaterIO.ScanLab"
    for extension in (True, False):
        path = widget if extension else app
        name = path.stem
        info = dict(CFBundleIdentifier=base + (".widget" if extension else ""),
                    CFBundleName=name, CFBundleExecutable=name, CFBundleVersion="3",
                    CFBundleShortVersionString="0.4", CFBundleInfoDictionaryVersion="6.0",
                    CFBundlePackageType="XPC!" if extension else "APPL",
                    CFBundleSupportedPlatforms=["iPhoneSimulator" if simulator else "iPhoneOS"],
                    MinimumOSVersion="26.0", UIDeviceFamily=[1])
        if extension:
            info["NSExtension"] = {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"}
        else:
            info.update(UILaunchScreen={}, NSSupportsLiveActivities=True, UIBackgroundModes=["bluetooth-central"],
                        NSBluetoothAlwaysUsageDescription="仅在手动试验中统计传感器广播回调，用于比较前台和后台扫描。")
        (path / "Info.plist").write_bytes(plistlib.dumps(info))
        flags = ["-application-extension"] if extension else []
        subprocess.run(["xcrun", "--sdk", sdk, "swiftc", "-sdk", sysroot, "-target", target, "-parse-as-library",
                        *flags, HERE / "ActivityState.swift", *([] if extension else [HERE / "ScanTrial.swift"]),
                        HERE / (name + ".swift"), "-o", path / name], check=True)
        if simulator:
            subprocess.run(["codesign", "--force", "--sign", "-", path], check=True)
    print(app)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--simulator", action="store_true")
    args = parser.parse_args()
    build(args.output.resolve(), args.simulator)
