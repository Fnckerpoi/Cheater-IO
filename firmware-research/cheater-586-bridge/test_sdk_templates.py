"""Offline SDK cross-check for the real Swift Sample widget_install output.

From the repository root, prepare the dashboard-service environment using uv and
Python 3.11+ (as required by dashboard-service/pyproject.toml and uv.lock):
    (cd dashboard-service && uv sync --locked)
    dashboard-service/.venv/bin/python -B firmware-research/cheater-586-bridge/test_sdk_templates.py
Requires swiftc and clang on PATH. Builds and runs only local fixtures in a
temporary directory; no device I/O.

TCE1 has no CardDocument schema, card ID/name, or component IDs. The card
ID/name come from widget_install; schema=1 and component IDs below are test
values used solely to express decoded geometry as a v1 SDK CardDocument.
"""
import base64
import copy
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PHONE = ROOT / "official-addon/ios130-edition/Sources/TurboAssistant"
EDITOR = ROOT / "official-addon/research/dashboard-editor-v1"
sys.path.insert(0, str(ROOT / "dashboard-service"))
from turbo_dashboard.contracts import Fault, validate

ALIGN = ("left", "center", "right")


def decode_frame(line):
    """Decode the TDCRequest framing actually printed by Sample.swift."""
    data = bytes.fromhex(line)
    pos = 0

    def number():
        nonlocal pos
        value = 0
        for shift in range(0, 35, 7):
            if pos >= len(data):
                raise ValueError("truncated varint")
            byte = data[pos]
            pos += 1
            value |= (byte & 127) << shift
            if byte < 128:
                if value > 0xffffffff:
                    raise ValueError("varint exceeds UInt32")
                return value
        raise ValueError("varint too long")

    if [number() for _ in range(5)] != [8, 1, 16, 18, 26]:
        raise ValueError("unexpected TDCRequest header")
    size = number()
    if not 0 < size <= 7500 or size > len(data) - pos:
        raise ValueError("invalid TDCRequest JSON length")
    payload = json.loads(data[pos:pos + size])
    pos += size
    if number() != 40:
        raise ValueError("missing sequence tag")
    sequence = number()
    if not sequence or number() != 48 or number() != 1 or pos != len(data):
        raise ValueError("invalid TDCRequest trailer")
    return sequence, payload


def decode_text_tce(data):
    """Parse TCE1 text records; other kinds deliberately fail this fixture."""
    if len(data) < 8:
        raise ValueError("short TCE1 header")
    magic, count, reserved, length = struct.unpack_from("<4sBBH", data)
    if magic != b"TCE1" or not 1 <= count <= 12 or reserved or length != len(data):
        raise ValueError("invalid TCE1 header")
    pos = 8
    result = []
    for index in range(count):
        if len(data) - pos < 10:
            raise ValueError("short TCE1 record")
        kind, x, y, w, h, font, align, reserved, length = struct.unpack_from("<BBBBBBBBH", data, pos)
        pos += 10
        if kind != 1 or reserved or align >= len(ALIGN) or length > len(data) - pos:
            raise ValueError("unsupported or malformed TCE1 text record")
        text = data[pos:pos + length].decode("utf-8")
        pos += length
        result.append(dict(id=f"test_{index}", kind="text", x=x, y=y, w=w, h=h,
                           font=font, align=ALIGN[align], text=text))
    if pos != len(data):
        raise ValueError("trailing TCE1 bytes")
    return result


def encode_text_tce(components):
    """Check that representable document fields reproduce the source wire bytes."""
    records = bytearray()
    for c in components:
        text = c["text"].encode("utf-8")
        records.extend(struct.pack("<BBBBBBBBH", 1, c["x"], c["y"], c["w"], c["h"],
                                   c["font"], ALIGN.index(c["align"]), 0, len(text)))
        records.extend(text)
    return struct.pack("<4sBBH", b"TCE1", len(components), 0, 8 + len(records)) + records


def overlaps(components):
    result = []
    for i, a in enumerate(components):
        for j in range(i + 1, len(components)):
            b = components[j]
            width = min(a["x"] + a["w"], b["x"] + b["w"]) - max(a["x"], b["x"])
            height = min(a["y"] + a["h"], b["y"] + b["h"]) - max(a["y"], b["y"])
            if width > 0 and height > 0:
                result.append((i, j, width, height))
    return result


NATIVE_HELPER = chr(10).join([
    '#include "cards.h"',
    "#include <stdio.h>",
    "int main(int argc, char **argv) {",
    "    if (argc != 2 || (argv[1][0] != '1' && argv[1][0] != '2') || argv[1][1]) return 4;",
    "    unsigned char bytes[TCE_MAX_BYTES + 1];",
    "    size_t n = fread(bytes, 1, sizeof bytes, stdin);",
    "    TCEDocument doc;",
    "    if (ferror(stdin) || !tce_decode(bytes, n, &doc)) return 2;",
    "    return br_template((unsigned)(argv[1][0] - '0'), &doc) ? 0 : 3;",
    "}",
    "",
])


class SDKTemplateProof(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="cheater-sdk-templates-")
        cls.addClassCleanup(cls.temp.cleanup)
        work = Path(cls.temp.name)
        cls.env = {**os.environ, "TMPDIR": str(work),
                   "CLANG_MODULE_CACHE_PATH": str(work / "clang-cache"),
                   "SWIFT_MODULECACHE_PATH": str(work / "swift-cache")}

        def checked(*args, **kwargs):
            try:
                return subprocess.run(args, cwd=ROOT, env=cls.env, check=True,
                                      stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=180, **kwargs)
            except subprocess.CalledProcessError as error:
                raise RuntimeError(f"{args[0]} failed:\n{error.stderr.decode(errors='replace')}") from error

        sample = work / "sample"
        sources = [*sorted(PHONE.glob("*.swift")), HERE / "DashboardTemplates.swift",
                   HERE / "SessionReplay.swift", HERE / "RelayTLSHost.swift", HERE / "Sample.swift"]
        checked("swiftc", "-D", "R3_RELAY_TEST", *map(str, sources), "-o", str(sample))
        lines = checked(str(sample), stdin=subprocess.DEVNULL).stdout.decode("utf-8").splitlines()
        if len(lines) < 2:
            raise RuntimeError("Swift Sample did not produce both widget_install frames")
        cls.frames = [decode_frame(line) for line in lines[:2]]

        helper = work / "template_check.c"
        helper.write_text(NATIVE_HELPER, encoding="utf-8")
        cls.native = work / "template_check"
        checked("clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
                "-I", str(EDITOR), "-I", str(HERE), str(helper),
                str(EDITOR / "editor.c"), "-o", str(cls.native))

    def native_result(self, bit, data):
        return subprocess.run([str(self.native), str(bit)], input=data, cwd=ROOT, env=self.env,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=10).returncode

    def extract(self, index, card, name):
        sequence, request = self.frames[index]
        self.assertEqual(sequence, 128 + index)
        self.assertEqual(request["cmd"], "widget_install")
        row = request["payload"]["data"]
        self.assertEqual((row["id"], row["name"], row["type"]), (card, name, "a2ui"))
        extra = json.loads(row["extras"])
        self.assertEqual((extra["widgetId"], extra["name"]), (card, name))
        ui = extra["uiContent"]
        self.assertEqual(ui["createSurface"]["surfaceId"], card)
        self.assertEqual(ui["updateComponents"]["surfaceId"], card)
        self.assertEqual(ui["createSurface"]["catalogId"],
                         "https://rayneo.com/a2ui/catalogs/glasses-base/v1/catalog.json")
        root, = ui["updateComponents"]["components"]
        self.assertEqual((root["id"], root["component"], root["variant"]), ("root", "Text", "caption"))
        self.assertTrue(root["text"].startswith("TCE1:"))
        encoded = root["text"][5:]
        raw = base64.b64decode(encoded, validate=True)
        self.assertEqual(base64.b64encode(raw).decode("ascii"), encoded)
        doc = dict(schema=1, id=card, name=name, components=decode_text_tce(raw))
        return raw, doc

    def test_actual_templates_against_sdk_and_receiver(self):
        for index, suffix, name, count in [(0, "aa", "FPS-Agent工作台", 4),
                                            (1, "scada", "FPS-SCADA", 3)]:
            with self.subTest(card=suffix):
                raw, doc = self.extract(index, "turbo_ui_card_c586_" + suffix, name)
                self.assertEqual(len(doc["components"]), count)
                self.assertEqual(doc["components"][0]["text"], name)
                self.assertTrue(all(c["text"] == "--" for c in doc["components"][1:]))
                sdk = validate(doc)
                self.assertEqual(sdk["valid"], True)
                self.assertEqual(sdk["wireBytes"], len(raw))
                self.assertEqual(sdk["pixelBytes"], 0)
                self.assertEqual(sdk["requiresFirmware"], "TCE1")
                self.assertIs(sdk["physicalVerified"], False)
                self.assertEqual(encode_text_tce(doc["components"]), raw)
                self.assertEqual(self.native_result(index + 1, raw), 0)
                print(f"{suffix}: {count} text components, {len(raw)} TCE1 bytes; "
                      f"SDK safe area 6..250 x 6..188 in 256x194; overlaps={overlaps(doc['components'])}")

    def test_rejection_controls_and_r3_stricter_layout(self):
        raw, doc = self.extract(0, "turbo_ui_card_c586_aa", "FPS-Agent工作台")
        with self.assertRaises(ValueError):
            decode_text_tce(raw[:-1])
        self.assertEqual(self.native_result(1, raw[:-1]), 2)
        invalid = copy.deepcopy(doc)
        invalid["components"][0]["x"] = 20  # x + width = 252, past the SDK safe area
        with self.assertRaises(Fault) as failure:
            validate(invalid)
        self.assertEqual(failure.exception.code, "bounds")
        changed = copy.deepcopy(doc)
        changed["components"][1]["y"] += 2
        self.assertTrue(validate(changed)["valid"])
        # Native result 3 means TCE decoding succeeded but the fixed R3 template did not match.
        self.assertEqual(self.native_result(1, encode_text_tce(changed["components"])), 3)
        print("Negative controls: truncation and unsafe bounds rejected; SDK-valid changed layout rejected by R3.")


if __name__ == "__main__":
    unittest.main(verbosity=2)
