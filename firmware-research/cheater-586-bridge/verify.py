"""Replay a synthetic 586 snapshot against a clean, pinned R2 tree. No device IO."""
import argparse
import ast
import hashlib
import io
import os
import platform
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
REV = "8dd237b8cc27d98eb666fb8c2ca0845291fca899"
BASE = "firmware-research/strix-1.0.8.13"
R2 = BASE + "-crown2-r2"


def run(*args, cwd=ROOT, **kwargs):
    return subprocess.run(args, cwd=cwd, check=True, **kwargs)


def snapshot(work, overlay=True):
    archive = work / "reference.tar"
    run("git", "archive", "-o", archive, REV, R2, BASE + "/stock")
    run("tar", "-xf", archive, "-C", work)
    tree = work / R2
    stock, = (work / BASE / "stock").glob("*.zip")
    candidate, = tree.glob("*.zip")
    spec = json.loads((tree / "build-inputs.json").read_text())
    for row in spec["sources"]:
        if hashlib.sha256((tree / row["path"]).read_bytes()).hexdigest() != row["sha256"]:
            raise ValueError(row["path"])
    audit = run("python3", "-E", tree / "build.py", "--stock", stock, "--audit", candidate, capture_output=True)
    result = json.loads(audit.stdout)
    print("Original R2 archive verified:", result["archiveSHA256"], flush=True)
    if overlay:
        apply_overlay(tree)
    return tree, spec


def apply_overlay(tree):
    run("git", "apply", "--check", HERE / "r2.patch", cwd=tree)
    run("git", "apply", HERE / "r2.patch", cwd=tree)
    shutil.copyfile(HERE / "cards.h", tree / "src/dashboard-compat-v1/cards.h")


def compile_arm(tree, spec, work, clang="clang"):
    body = ast.parse((tree / "build.py").read_text()).body
    flags = next(ast.literal_eval(n.value) for n in body if isinstance(n, ast.Assign)
                 and getattr(n.targets[0], "id", "") == "FLAGS")
    src = tree / "src"
    for i, unit in enumerate(spec["sources"]):
        run(clang, *flags, "-I", src, "-I", src / "app-runtime-v1/arm-include",
            "-I", tree / "include", "-I", src / "dashboard-editor-v1",
            "-include", src / "firmware_profile.h", "-c", tree / unit["path"],
            "-o", work / f"{i}.o")
    print("ARM compilation passed:", len(spec["sources"]), "units.", flush=True)


def decode(packet, expected_sequence=None):
    raw = iter(bytes.fromhex(packet))
    def number():
        n = 0
        for shift in range(0, 35, 7):
            byte = next(raw)
            n |= (byte & 127) << shift
            if byte < 128:
                return n
        raise ValueError("varint too long")
    assert [number() for _ in range(5)] == [8, 1, 16, 18, 26]
    size = number()
    assert 0 < size <= 7500
    obj = json.loads(bytes(next(raw) for _ in range(size)))
    assert number() == 40
    sequence = number()
    assert sequence > 0 and (expected_sequence is None or sequence == expected_sequence)
    assert number() == 48 and number() == 1
    assert not list(raw)
    return obj


def rapp_fixture(work, dependencies):
    # Compile against the installed SDK contract, execute only our local sample under Node.
    deps = dependencies.resolve()
    api = deps / "@rayneo/rapp-pack/api"
    if json.loads((api.parent / "package.json").read_text())["version"] != "1.0.0":
        raise ValueError("Expected @rayneo/rapp-pack 1.0.0")
    shutil.copyfile(HERE / "RAppSource.ts", work / "RAppSource.ts")
    project = {"compilerOptions": {"strict": True, "module": "commonjs", "target": "ES2022",
                "lib": ["ES2022"], "skipLibCheck": True, "types": [],
                "paths": {"rapp": [str(api / "index.d.ts")]}},
               "files": ["RAppSource.ts", str(api / "standard.d.ts")]}
    (work / "tsconfig.json").write_text(json.dumps(project))
    run("node", deps / "typescript/bin/tsc", "-p", work)
    script = "require('./RAppSource.js').replay({write: s => process.stdout.write(s)})"
    result = run("node", "-e", script, cwd=work, capture_output=True, text=True)
    assert len(result.stdout.splitlines()) == 2
    return result.stdout


def check_client_payload(intermediate, reference):
    # Hash and inspect the same snapshot. The reference is never extracted or executed.
    data = reference.read_bytes()
    if hashlib.sha256(data).hexdigest() != "06955bec3f6fdc154ddf63348fcbb5ffff3d4fa818b5ad0da10589052c0a8af7":
        raise ValueError("Expected the 0.3.5+10 DevTool reference")
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        entries = [name for name in archive.namelist() if name != "META-INF/rpk-signature.json"]
        for entry in entries:
            local = intermediate / entry
            if not local.is_file() or local.read_bytes() != archive.read(entry):
                raise ValueError("Client differs from DevTool reference: " + entry)
    return len(entries)


def compile_client(work, dependencies, reference):
    # The SDK compiles our existing app. The local mock supplies TLS and scene APIs.
    source = ROOT / "official-addon/ios130-edition/widget-probe"
    app = work / "widget-probe"
    app.mkdir()
    for name in ("src", "res"):
        shutil.copytree(source / name, app / name)
    for name in ("manifest.json", "tsconfig.json", "package.json", "smoke.mjs"):
        shutil.copyfile(source / name, app / name)
    (app / "node_modules").symlink_to(dependencies.resolve(), target_is_directory=True)
    cli = app / "node_modules/@rayneo/rapp-pack/packer/cli.mjs"
    for command in ("check", "build"):
        run("node", cli, command, cwd=app, timeout=60)
    run("node", app / "smoke.mjs", cwd=app, timeout=30)
    if reference is not None:
        count = check_client_payload(app / "build/intermediate", reference)
        print(f"DevTool 0.3.5+10 reference matched: {count} payload files.")
    return app / "smoke.mjs"


def replay(tree, work, dependencies=None, reference=None, simulator=None):
    src = tree / "src"
    editor = src / "dashboard-editor-v1"
    compat = src / "dashboard-compat-v1"
    phone = ROOT / "official-addon/ios130-edition/Sources/TurboAssistant"
    sources = [*sorted(phone.glob("*.swift")), HERE / "DashboardTemplates.swift",
               HERE / "SessionReplay.swift", HERE / "RelayTLSHost.swift", HERE / "Sample.swift"]
    run("swiftc", "-D", "R3_RELAY_TEST", *sources, "-o", work / "sample")
    legacy = ROOT / "official-addon/ios107-edition"
    run("clang", "-fobjc-arc", "-framework", "Foundation", "-I", legacy,
        HERE / "WireReference.m", legacy / "A2UIProtocol.m", "-o", work / "wire-reference")
    request = run(work / "sample", "--wire-query", stdout=subprocess.PIPE).stdout
    reply = run(work / "wire-reference", input=request, stdout=subprocess.PIPE).stdout
    run(work / "sample", "--wire-reply", input=reply)
    fixture = rapp_fixture(work, dependencies) if dependencies else ""
    args = ["--rapp-fixture"] if dependencies else []
    packets = run(work / "sample", *args, input=fixture, capture_output=True, text=True).stdout.splitlines()
    assert len(packets) == (12 if dependencies else 10)
    relay = [decode(packet, i) for i, packet in enumerate(packets[10:], 200)]
    if dependencies:
        assert relay == [{"cmd": "cheater_cards_v2", "payload": {"data": line}} for line in [
            "3|89900|2571|101920|9900", "5|89900|2603|101870|9900"]]
        client = compile_client(work, dependencies, reference)
        program = work / "sample"
        if simulator:
            sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path",
                      stdout=subprocess.PIPE, text=True).stdout.strip()
            program = work / "relay-simulator"
            run("swiftc", "-D", "R3_RELAY_TEST", "-sdk", sdk, "-target",
                platform.machine() + "-apple-ios16.0-simulator", *sources, "-o", program,
                env={**os.environ, "SDKROOT": sdk})
        tls = run("node", HERE / "verify-write.mjs", program, work / "RAppSource.js", client,
                  *([simulator] if simulator else []),
                  cwd=work, timeout=90, stdout=subprocess.PIPE, text=True).stdout.splitlines()
        assert len(tls) == 4
        deliveries_tls = []
        for pair in (tls[:2], tls[2:]):
            decoded = []
            for i, (line, ref) in enumerate(zip(pair, relay), 2):
                actual = decode(line, i)
                assert actual["cmd"] == ref["cmd"]
                fields = actual["payload"]["data"].split("|")
                expected = ref["payload"]["data"].split("|")
                assert len(fields) == 5 and fields[0] == expected[0] and fields[2:4] == expected[2:4]
                assert 0 < int(fields[4]) <= 10000 and int(fields[1]) == int(fields[4]) + 80000
                decoded.append(actual)
            deliveries_tls.append(decoded)
        print("586 TLS: seven invalid samples refused, compiled client and six negative channel cases passed.")
    aa, scada, *updates = map(decode, packets[:6])
    deliveries = [decode(packet, i) for i, packet in enumerate(packets[6:10], 3)]
    assert deliveries == [{"cmd": "cheater_cards_v2", "payload": {"data": line}} for line in [
        "5|88950|2571|101920|450|问 核对温度|答 温度正常",
        "3|87950|0|0|0|问 核对温度|",
        "0|0|2571|101920|450",
        "5|88950|0|0|0|问 核对温度|答 温度正常",
    ]]
    print("Session replay passed: capability, ownership, one in flight, coalescing, timeout, reconnect, per-card data.")
    encoded = []
    for kind, request in zip(("aa", "scada"), (aa, scada)):
        assert request["cmd"] == "widget_install"
        row = request["payload"]["data"]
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
    def check_native(extra, sequence):
        run(work / "replay", *encoded, *(item["payload"]["data"] for item in updates + deliveries + extra),
            *([str(sequence)] if extra else []))
    check_native(relay, 200)
    if dependencies:
        for pair in deliveries_tls:
            check_native(pair, 2)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions must be enabled")
    parser = argparse.ArgumentParser()
    parser.add_argument("--rapp-deps", type=Path, help="node_modules with TypeScript and @rayneo/rapp-pack 1.0.0")
    parser.add_argument("--reference-rpk", type=Path, help="compare compiled files to the 0.3.5+10 DevTool package")
    parser.add_argument("--simulator", help="use a booted iOS simulator for the Swift TLS endpoint")
    args = parser.parse_args()
    if (args.reference_rpk or args.simulator) and not args.rapp_deps:
        parser.error("--reference-rpk and --simulator require --rapp-deps")
    with tempfile.TemporaryDirectory(prefix="cheater-bridge-") as tmp:
        work = Path(tmp)
        tree, spec = snapshot(work)
        compile_arm(tree, spec, work)
        replay(tree, work, args.rapp_deps, args.reference_rpk, args.simulator)
