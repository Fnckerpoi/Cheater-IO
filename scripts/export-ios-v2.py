"""Export the working tree into separate iOS V2 and APP107 source archives."""
from pathlib import Path
import argparse
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]
V2 = "official-addon/ios130-edition/"
LEGACY = "official-addon/ios107-edition/"
COMMON = {"LICENSE", "NOTICE", "THIRD_PARTY_NOTICES.md", ".gitignore"}
SHARED = {LEGACY + name for name in (
    "SubtitleHUDCore.h", "SubtitleHUDCore.m", "macho-embed.mjs", "host-compatibility.mjs",
)}
AUDITS = {f"official-apps/ios/{v}/audit.json" for v in ("1.1.1", "1.0.30")}
COMPANIONS = {
    "official-addon/PrivateBootstrap.h", "official-addon/PrivateBootstrap.m",
    "official-addon/Core.h", "official-addon/amap-resources.mjs",
    "official-addon/music/Beans-MIT-LICENSE.txt",
    "official-addon/docs/MODEL_TAKEOVER_MECHANISM.md",
    "official-addon/docs/V2_USER_GUIDE.md",
    "official-addon/local-translation/package-resources.mjs",
    "firmware-research/strix-1.0.5.5/stock/Strix-OS-1.0.5.5-original.zip",
}


def export(folder, name, members):
    target = folder / (name + ".zip")
    for entry in members:
        path = ROOT / entry
        if not path.is_file() or path.resolve() != path or path.suffix.lower() in {".ipa", ".key", ".p12", ".pem", ".mobileprovision"}:
            raise ValueError(f"Missing or unsupported input: {entry}")
    with zipfile.ZipFile(target, "x", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for entry in sorted(members):
            path = ROOT / entry
            info = zipfile.ZipInfo(entry)
            info.external_attr = (0o100755 if path.stat().st_mode & 0o111 else 0o100644) << 16
            archive.writestr(info, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
    with zipfile.ZipFile(target) as archive:
        if set(archive.namelist()) != members or archive.testzip() is not None:
            raise RuntimeError(f"Invalid archive: {target}")
    print(f"{name}: {len(members)} files, {target.stat().st_size} bytes")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new output directory")
    folder = parser.parse_args().output
    inputs = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT)
    tracked = set(inputs.decode().rstrip("\0").split("\0"))
    current = {p for p in tracked if p.startswith(V2)} | SHARED | AUDITS | COMMON | {V2 + "ASSISTANT.md"}
    current.add(V2 + "Sources/TurboAssistant/GlassesInteraction.swift")
    current.add(V2 + "Sources/TurboAssistant/ExperimentalOTA.swift")
    current.add(V2 + "Sources/TurboAssistant/ExperimentalOTAScreen.swift")
    current.add(V2 + "Tests/TurboAssistantTests/ExperimentalOTATests.swift")
    current.add(V2 + "OTA.md")
    current.update(V2 + path for path in (
        "Embedded/HostCompatibility.h",
        "Embedded/DashboardTransport586.h",
        "Embedded/DashboardTransport586.m",
        "Embedded/DashboardTransport586Tests.m",
        "Embedded/ExperimentalOTA586.h",
        "Embedded/ExperimentalOTA586.m",
        "Embedded/ExperimentalOTAFeed586.h",
        "Embedded/ExperimentalOTAFeed586.m",
        "Embedded/ExperimentalOTAFeed586Tests.m",
        "Embedded/ExperimentalOTAFlash586.h",
        "Embedded/ExperimentalOTAFlash586.m",
        "Embedded/ExperimentalOTAFlash586Tests.m",
        "Embedded/ExperimentalOTAPreflight586Tests.m",
        "Embedded/OTA586Bridge.h",
        "Integration/OTAFlashModelFixture.swift",
        "Sources/TurboAssistant/DashboardLink586.swift",
        "Sources/TurboAssistant/ExperimentalOTA586Screen.swift",
        "Sources/TurboAssistant/OTAFlashBridge.swift",
        "Tests/TurboAssistantTests/DashboardLink586Tests.swift",
        "package-ota586.mjs",
        "package-ota586.test.mjs",
        "publish_build.py",
        "route-hash-586.mjs",
        "test_dashboard586.py",
        "test_feed586.py",
        "test_ota586.py",
        "test_publish_build.py",
    ))
    current.add(V2 + "Integration/RadioBaseline.swift")
    current.add(V2 + "Integration/CheckRadioBaseline.swift")
    current.add(V2 + "Integration/inspect_baseline.py")
    current.add(V2 + "Integration/test_inspect_baseline.py")
    current.add("firmware-research/cheater-586-bridge/live-activity/ScanTrial.swift")
    current.add("firmware-research/cheater-586-bridge/live-activity/ActivityState.swift")
    current.update("firmware-research/cheater-586-bridge/live-activity/" + path for path in (
        "ScanWidget.swift", "Widget-Info.plist", "ScanLab.xcodeproj/project.pbxproj",
        "ScanLab.swift", "App-Info.plist", "README.md", "build.py", "CheckState.swift",
    ))
    current.add(V2 + "Sources/TurboAssistant/SensorActivity.swift")
    current.add(V2 + "Sources/TurboAssistant/DualCardSync.swift")
    current.add(V2 + "Sources/TurboAssistant/DualCardTLS.swift")
    current.add(V2 + "Tests/TurboAssistantTests/DualCardSyncTests.swift")
    current.update(V2 + "Sources/TurboAssistant/" + path for path in (
        "R3WriteProbe.swift", "R3CardSample.swift", "DashboardBridge.swift",
        "DashboardSession.swift", "DashboardDriver.swift", "DashboardWire.swift",
        "DashboardObservation.swift", "DashboardProvider.swift",
    ))
    current.update(V2 + "Tests/TurboAssistantTests/" + path for path in (
        "R3CardSampleTests.swift", "DashboardDriverTests.swift", "DashboardWireTests.swift",
    ))
    current.update(V2 + "Integration/" + path for path in (
        "SampleHost.swift", "verify-tls.mjs", "verify-recovery.mjs", "WriteProbeHost.swift",
        "ReviewHost.swift", "RevocationCheck.swift", "CheckDashboardProvider.m",
        "verify-write-probe.mjs", "inspect-write-receipt.mjs", "inspect-write-receipt.test.mjs",
    ))
    current.update(V2 + "widget-probe/" + path for path in (
        "README.md", "manifest.json", "package.json", "tsconfig.json", "smoke.mjs",
        "res/strings/en-US.json", "res/strings/zh-CN.json", "src/main.ts", "src/widgets.ts", "src/live.ts",
    ))
    # Keep the old build as a unit. Its UI and link list reference other legacy modules.
    prefixes = (LEGACY, "official-addon/knowledge-bridge/", "official-apps/ios/1.0.7/",
                "firmware-research/strix-1.0.5.5-tmg2/", "firmware-research/strix-1.0.5.5/stock/")
    legacy = {p for p in tracked if p.startswith(prefixes)} | COMPANIONS | SHARED | COMMON
    legacy.update(p for p in tracked if p.startswith("official-addon/Profile"))
    required = {V2 + "build.sh", V2 + "package.mjs", LEGACY + "Addon.m", LEGACY + "ExperimentalOTA.m",
                LEGACY + "WebSearch.m", "firmware-research/strix-1.0.5.5-tmg2/build.py"}
    if missing := (required | COMPANIONS | SHARED | AUDITS) - tracked:
        raise ValueError(f"Missing tracked inputs: {sorted(missing)}")
    folder.mkdir(parents=True, exist_ok=False)
    export(folder, "Cheater-ios-v2", current)
    export(folder, "Cheater-APP107-compat", legacy)


if __name__ == "__main__":
    main()
