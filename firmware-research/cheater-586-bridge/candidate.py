"""Reproducible T10813 CROWN-R3 lab build. No installer or device access."""
import argparse
import copy
import hashlib
import json
import shutil
import sys
import tempfile
import zipfile
from pathlib import Path

from link_check import check_layout, digest, link, validate_manifest
from verify import BASE, HERE, REV, apply_overlay, run, snapshot
from audit_candidate import audit, require

NAME = "T10813-CROWN-R3-layout1-lab.zip"
EXPECTED = {
    "cards.h": "951ca11e13fb79fee24f8141ec39c502a524c29463d76d4003af04fe5cc582cf",
    "r2.patch": "2440ebe2b3e2c469151de5d0652e2dbcf569d57a730808dd06baa33a87e0a417",
}
MODULE = "9c007c1a24e889525dd7f2c55827435d2aaba4992efd983c9a89ee14d543b619"


def write_json(path, data):
    with path.open("x", encoding="utf-8") as stream:
        json.dump(data, stream, ensure_ascii=False, indent=2, sort_keys=True)
        stream.write("\n")


def linked_edits(work, llvm, baseline, addresses):
    # Only the original manifest may choose the reference sites, kinds and symbols.
    # Link them in separate sections and preserve any trailing padding verbatim.
    work.mkdir()
    edits = copy.deepcopy(baseline["edits"])
    assembly = [".syntax unified", ".thumb"]
    sections = ["SECTIONS {"]
    bindings = {}
    for index, edit in sorted(enumerate(edits), key=lambda item: int(item[1]["offset"], 16)):
        ref = edit.get("relocation")
        if not ref:
            continue
        target = ref["targetSymbol"]
        require(target.isidentifier() and ref["kind"] in ("BL", "B.W"), "unexpected R2 reference")
        section = f".ref{index}"
        address = 0x10190000 + int(edit["offset"], 16)
        assembly.extend([f'.section {section},"ax",%progbits', ".thumb_func", f"site{index}:",
                         f"  {ref['kind'].lower()} {target}"])
        sections.append(f" {section} {address:#x} : {{ *({section}) }}")
        bindings[target] = addresses[target]
    sections.append("}")
    sections.extend(f"{name} = {addr:#x} + 1;" for name, addr in bindings.items())
    (work / "refs.s").write_text("\n".join(assembly) + "\n")
    (work / "refs.ld").write_text("\n".join(sections) + "\n")
    run(llvm / "clang", "--target=arm-none-eabi", "-mcpu=cortex-m33", "-mthumb",
        "-c", "refs.s", "-o", "refs.o", cwd=work)
    run(llvm / "ld.lld", "--fatal-warnings", "--no-undefined", "-e", "0", "-T", "refs.ld",
        "refs.o", "-o", "refs.elf", cwd=work)
    for i, entry in enumerate(edits):
        if "relocation" in entry:
            run(llvm / "llvm-objcopy", "-O", "binary", f"--only-section=.ref{i}",
                "refs.elf", "ref.bin", cwd=work)
            word = (work / "ref.bin").read_bytes()
            require(len(word) == 4, "unexpected linker output size")
            entry["after"] = word.hex() + entry["after"][8:]
    return edits


def build(work, llvm, output):
    for name, expected in EXPECTED.items():
        require(digest(HERE / name) == expected, f"unexpected input {name}")
    require("19.1.5" in run(llvm / "clang", "--version", capture_output=True, text=True).stdout.splitlines()[0],
            "compiler mismatch")
    tree, base = snapshot(work, overlay=False)
    validate_manifest((tree / "build-inputs.json").read_bytes())
    stock, = (work / BASE / "stock").glob("*.zip")
    for label in ("clean", "bridge"):
        (work / label).mkdir()
    size, sha, addresses = link(tree, base, work / "clean", llvm)
    require((size, sha) == (base["moduleBytes"], base["moduleSHA256"]), "clean module mismatch")
    require(addresses == {k: int(v, 16) for k, v in base["moduleLayout"]["entrypoints"].items()},
            "clean entry mismatch")
    check_layout(base, size, addresses)
    require(linked_edits(work / "clean-refs", llvm, base, addresses) == base["edits"],
            "linker does not reproduce the original manifest")
    apply_overlay(tree)
    size, sha, addresses = link(tree, base, work / "bridge", llvm)
    require(size == 88320 and sha == MODULE, "module differs from reviewed R3 layout")
    check_layout(base, size, addresses)
    spec = copy.deepcopy(base)
    spec.update(archiveName=NAME, moduleBytes=size, moduleSHA256=sha,
                moduleLayout=dict(bytes=size, sha256=sha, entrypoints={k: hex(v) for k, v in addresses.items()}),
                edits=linked_edits(work / "lab-refs", llvm, base, addresses),
                release="CROWN-R3-layout1", sourceRevision=REV, overlay=EXPECTED)
    for unit in spec["sources"]:
        unit["sha256"] = digest(tree / unit["path"])
    # Derive new identities without changing the published R2 manifest or verifier.
    with zipfile.ZipFile(stock) as archive:
        names = archive.namelist()
        payloads = {name: archive.read(name) for name in names}
    ap_name, index_name = "nuttx_ap.bin", "OtaFileInfo.json"
    original = payloads[ap_name]
    module = (work / "bridge/module.bin").read_bytes()
    original_end = len(original) - 8
    image = bytearray(original[:original_end])
    for entry in spec["edits"]:
        start = int(entry["offset"], 16)
        before, after = bytes.fromhex(entry["before"]), bytes.fromhex(entry["after"])
        require(image[start:start+len(before)] == before and len(before) == len(after), "base bytes differ")
        image[start:start+len(before)] = after
    image.extend(bytes(-len(image) % 64))
    image.extend(module)
    image.extend(bytes(-len(image) % 4))
    image.extend(original[-8:])
    require(len(image) <= 9600000, "AP capacity exceeded")
    spec["apBytes"] = len(image)
    spec["apSHA256"] = hashlib.sha256(image).hexdigest()
    payloads[ap_name] = image
    rows = json.loads(payloads[index_name])
    ap_row, = [row for row in rows if row["Name"] == ap_name]
    ap_row.update(Size=len(image), Md5=hashlib.md5(image).hexdigest())
    payloads[index_name] = (json.dumps(rows, indent=2) + "\n").encode()
    staging = work / "review"
    staging.mkdir()
    with zipfile.ZipFile(staging / NAME, "x", compression=zipfile.ZIP_DEFLATED) as archive:
        for name in names:
            info = zipfile.ZipInfo(name, (2026, 12, 17, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, payloads[name], compresslevel=9)
    spec["archiveSHA256"] = digest(staging / NAME)
    write_json(staging / "build-inputs.json", spec)
    # Keep reference builder checks intact, in an isolated directory with the new manifest.
    validator = work / "validator"
    validator.mkdir()
    shutil.copyfile(tree / "build.py", validator / "build.py")
    shutil.copyfile(staging / "build-inputs.json", validator / "build-inputs.json")
    result = run(sys.executable, "-E", validator / "build.py", "--stock", stock, "--audit", staging / NAME,
                 text=True, capture_output=True)
    write_json(staging / "verification.json", json.loads(result.stdout))
    independent = audit(staging, llvm)
    write_json(staging / "independent-verification.json", independent)
    shutil.copytree(staging, output)
    print(json.dumps(independent, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--llvm-bin", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    if not __debug__ or args.out.exists():
        parser.error("use normal Python and an absent output directory")
    with tempfile.TemporaryDirectory(prefix="crown-r3-build-") as scratch:
        build(Path(scratch), args.llvm_bin.resolve(), args.out.resolve())
