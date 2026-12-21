"""Host replay of the reviewed R3 card vectors against the ececwxwv overlaid editor.

Reproduces the tree-dependent slice of verify.replay: the phone-side fixtures are
unchanged from R3.7, while editor.c and compat.c come from the ececwxwv tree with
the cards.h + r2.patch overlay applied. No ARM toolchain or device access.
"""
import argparse
import hashlib
import subprocess
import json
import shutil
import tempfile
from pathlib import Path

from candidate_ececwxwv import EXPECTED, ROOT, apply_overlay
from verify import HERE, decode, run


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args()
    if not __debug__:
        raise RuntimeError("Use Python without -O")
    base = ROOT / "firmware-research/strix-1.0.7.15"
    with tempfile.TemporaryDirectory(prefix="r3-ecec-editor-") as tmp:
        work = Path(tmp)
        tree = work / "tree"
        shutil.copytree(base, tree, ignore=shutil.ignore_patterns("*.zip"))
        apply_overlay(tree)
        editor = tree / "src/dashboard-editor-v1"
        compat = tree / "src/dashboard-compat-v1"
        phone = ROOT / "official-addon/ios130-edition/Sources/TurboAssistant"
        legacy = ROOT / "official-addon/ios107-edition"
        sources = [*sorted(phone.glob("*.swift")), HERE / "DashboardTemplates.swift",
                   HERE / "SessionReplay.swift", HERE / "RelayTLSHost.swift", HERE / "Sample.swift"]
        run("swiftc", "-D", "R3_RELAY_TEST", *sources, "-o", work / "sample")
        run("clang", "-fobjc-arc", "-framework", "Foundation", "-I", legacy,
            HERE / "WireReference.m", legacy / "A2UIProtocol.m", "-o", work / "wire-reference")
        request = run(work / "sample", "--wire-query", stdout=subprocess.PIPE).stdout
        reply = run(work / "wire-reference", input=request, stdout=subprocess.PIPE).stdout
        run(work / "sample", "--wire-reply", input=reply)
        packets = run(work / "sample", capture_output=True, text=True).stdout.splitlines()
        assert len(packets) == 10, len(packets)
        aa, scada, *updates = map(decode, packets[:6])
        deliveries = [decode(packet, i) for i, packet in enumerate(packets[6:10], 3)]
        assert deliveries == [{"cmd": "cheater_cards_v2", "payload": {"data": line}} for line in [
            "5|88950|2571|101920|450|问 核对温度|答 温度正常",
            "3|87950|0|0|0|问 核对温度|",
            "0|0|2571|101920|450",
            "5|88950|0|0|0|问 核对温度|答 温度正常",
        ]]
        encoded = []
        for kind, request_row in zip(("aa", "scada"), (aa, scada)):
            assert request_row["cmd"] == "widget_install"
            row = request_row["payload"]["data"]
            extra = json.loads(row["extras"])
            assert row["type"] == "a2ui" and row["name"] == extra["name"]
            assert row["id"] == extra["widgetId"] == "turbo_ui_card_c586_" + kind
            ui = extra["uiContent"]
            assert ui["createSurface"]["surfaceId"] == ui["updateComponents"]["surfaceId"] == row["id"]
            assert ui["createSurface"]["catalogId"] == "https://rayneo.com/a2ui/catalogs/glasses-base/v1/catalog.json"
            root, = ui["updateComponents"]["components"]
            assert root["id"] == "root" and root["component"] == "Text" and root["text"].startswith("TCE1:")
            encoded.append(root["text"][5:])
        expected = ["3|89000|2571|101920|500", "5|89000|2571|101920|500|问 检查构建|答 构建通过",
                    "3|89000|2571|101920|500|问 核对温度|", "5|89000|2571|101920|500|问 核对温度|答 温度正常"]
        assert updates == [{"cmd": "cheater_cards_v2", "payload": {"data": line}} for line in expected]
        run("clang", "-std=c11", "-Wall", "-Wextra", "-Werror", "-I", editor, "-I", compat,
            HERE / "Replay.c", editor / "editor.c", compat / "compat.c", "-o", work / "replay")
        run(work / "replay", *encoded, *(item["payload"]["data"] for item in updates + deliveries))
        overlay = {"cards.h": HERE.name and "cards.h", "r2.patch": "r2.patch"}
        print(json.dumps({
            "tree": "1.0.7.15 + cards.h + r2.patch",
            "editorReplay": "passed",
            "vectorCount": len(encoded) + len(updates) + len(deliveries),
            "overlayDigests": {name: hashlib.sha256(
                (HERE / name).read_bytes()).hexdigest()[:16] for name in sorted(EXPECTED)},
        }, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()