"""Reproducible T10813 CROWN-R3 lab build on the 1.0.7.15 CROWN2 base.

The ececwxwv manifest carries no relocation metadata, so the reference sites are
recovered by disassembling the pinned edit words against a byte-exact clean module
rebuild, then proven by relinking them back to the original bytes. No installer or
device access.
"""
import argparse
import copy
import hashlib
import importlib.util
import json
import shutil
import sys
import tempfile
import zipfile
from pathlib import Path

from audit_candidate import decode, require
from link_check import digest, run

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BASE_DIR = ROOT / "firmware-research/strix-1.0.7.15"

NAME = "T10813-CROWN-R3-ececwxwv-lab.zip"
FLASH = 0x10190000
MANIFEST_SHA256 = "856b176d18d526f029d833df4646ebc75034b7f2c8eb9601d12a83c85f8b9d0d"
R2_COMMIT = "8dd237b8cc27d98eb666fb8c2ca0845291fca899"
CLEAN_MODULE_BYTES = 204672
CLEAN_MODULE_SHA256 = "06f153990494a821191d716c43c1a30efc4c22b43a8b87575d59ff12e4ff2b9b"
EXPECTED = {
    "cards.h": "951ca11e13fb79fee24f8141ec39c502a524c29463d76d4003af04fe5cc582cf",
    "r2.patch": "2440ebe2b3e2c469151de5d0652e2dbcf569d57a730808dd06baa33a87e0a417",
}
EDIT_KEYS = ("name", "offset", "before", "after")


def write_json(path, data):
    with path.open("x", encoding="utf-8") as stream:
        json.dump(data, stream, ensure_ascii=False, indent=2, sort_keys=True)
        stream.write("\n")


def load_build_module(directory):
    spec = importlib.util.spec_from_file_location("strix_build", directory / "build.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def symbol_table(elf, llvm, wanted=None):
    listing = run(llvm / "llvm-nm", "--defined-only", elf, capture_output=True, text=True).stdout
    addresses = {}
    for row in listing.splitlines():
        parts = row.split()
        if len(parts) == 3 and parts[1] in ("T", "t"):
            address = int(parts[0], 16)
            if parts[2] in addresses:
                raise ValueError("Duplicate symbol address: " + parts[2])
            addresses.setdefault(address, parts[2])
            addresses.setdefault(address | 1, parts[2])
    if wanted:
        missing = sorted(set(wanted) - set(addresses.values()))
        if missing:
            raise ValueError("Missing symbols: " + ", ".join(missing))
    return addresses


def decode_instruction(llvm, tmp, data, address):
    # Disassemble one or two Thumb halfwords and report the instruction at address.
    import re
    import subprocess
    (tmp / "ref.bin").write_bytes(data)
    subprocess.run([str(llvm / "llvm-objcopy"), "-I", "binary", "-O", "elf32-littlearm", "-B", "arm",
                    "--rename-section", ".data=.text,alloc,load,readonly,code,contents",
                    "ref.bin", "ref.elf"], cwd=tmp, check=True)
    listing = subprocess.check_output([str(llvm / "llvm-objdump"), "-D", "-j", ".text",
                                       "--triple=thumbv8m.main-none-eabi", f"--adjust-vma={address:#x}",
                                       "ref.elf"], cwd=tmp, text=True)
    match = re.search(rf"(?m)^\s*{address:x}:\s+[0-9a-f]{{4}}(?:\s+[0-9a-f]{{4}})?\s+(\S+)\s*(.*)$", listing)
    require(match, "instruction not recognized")
    return match[1], match[2]


def derive_relocations(work, llvm, base, symbols):
    # Recover the reference site of every edit by decoding its patched branch word
    # and mapping the destination onto the byte-exact clean module symbols.
    # Edits shorter than a 32-bit branch carry no reference; prove that instead.
    tmp = work / "dis"
    tmp.mkdir(parents=True)
    recovered = []
    for edit in base["edits"]:
        word = bytes.fromhex(edit["after"])
        if len(word) < 4:
            mnemonic, operands = decode_instruction(llvm, tmp, word, FLASH + int(edit["offset"], 16))
            no_reference = {"b", "bl", "blx", "cbz", "cbnz", "tbb", "tbh"}
            require(mnemonic not in no_reference and "[pc" not in operands,
                    f"short edit word carries a reference: {edit['name']} {mnemonic}")
            recovered.append({**edit})
            continue
        kind, target = decode(llvm, tmp, word[:4], FLASH + int(edit["offset"], 16))
        symbol = symbols.get(target) or symbols.get(target | 1)
        require(symbol, f"unresolved reference {edit['name']} -> {target:#x}")
        recovered.append({**edit, "relocation": {"kind": kind, "targetSymbol": symbol}})
    return recovered


def linked_edits(work, llvm, baseline, addresses):
    # Only the recovered manifest may choose the reference sites, kinds and symbols.
    # Link them in separate sections and preserve any trailing padding verbatim.
    work.mkdir()
    edits = copy.deepcopy(baseline)
    assembly = [".syntax unified", ".thumb"]
    sections = ["SECTIONS {"]
    bindings = {}
    for index, edit in sorted(enumerate(edits), key=lambda item: int(item[1]["offset"], 16)):
        ref = edit.get("relocation")
        if not ref:
            continue
        target = ref["targetSymbol"]
        require(target.isidentifier() and ref["kind"] in ("BL", "B.W"), "unexpected reference")
        section = f".ref{index}"
        address = FLASH + int(edit["offset"], 16)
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
    for index, entry in enumerate(edits):
        if "relocation" not in entry:
            continue
        run(llvm / "llvm-objcopy", "-O", "binary", f"--only-section=.ref{index}",
            "refs.elf", "ref.bin", cwd=work)
        word = (work / "ref.bin").read_bytes()
        require(len(word) == 4, "unexpected linker output size")
        entry["after"] = word.hex() + entry["after"][8:]
    return edits


EDITOR_H_SHA256 = "6ede2091193a48dd51059c04bb7069cb396ec9bf7c8055e8f63e18a71f62d95c"


def apply_overlay(tree):
    run("git", "apply", "--check", HERE / "r2.patch", cwd=tree)
    run("git", "apply", HERE / "r2.patch", cwd=tree)
    shutil.copyfile(HERE / "cards.h", tree / "src/dashboard-compat-v1/cards.h")
    # cards.h includes "editor.h" by name; both bases ship the identical header
    # (R2 8dd237b8 == ececwxwv, sha256 pinned), so resolve the quoted include
    # locally instead of altering the publisher build flags.
    editor = tree / "src/dashboard-editor-v1/editor.h"
    require(digest(editor) == EDITOR_H_SHA256, "unexpected editor.h")
    shutil.copyfile(editor, tree / "src/dashboard-compat-v1/editor.h")


def build(work, llvm, output):
    for name, expected in EXPECTED.items():
        require(digest(HERE / name) == expected, f"unexpected input {name}")
    manifest_path = BASE_DIR / "build-inputs.json"
    require(digest(manifest_path) == MANIFEST_SHA256, "unexpected base manifest")
    require("15.0.4" in run(llvm / "clang", "--version", capture_output=True, text=True).stdout.splitlines()[0],
            "compiler mismatch")
    base = json.loads(manifest_path.read_text())
    stock, = (BASE_DIR / "stock").glob("*.zip")
    require(digest(stock) == base["stockSHA256"], "unexpected stock archive")

    tree = work / "tree"
    shutil.copytree(BASE_DIR, tree, ignore=shutil.ignore_patterns("*.zip"))
    build_module = load_build_module(tree)

    # Clean module: the pinned CROWN2 release must rebuild byte-exactly.
    (work / "clean").mkdir(parents=True)
    clean = build_module.compile_module(llvm, work / "clean", base["sources"])
    require((len(clean), digest(work / "clean" / "module.bin")) ==
            (CLEAN_MODULE_BYTES, CLEAN_MODULE_SHA256), "clean module mismatch")
    clean_symbols = symbol_table(work / "clean" / "module.elf", llvm)

    # Recover the reference sites of the pinned edits and prove them by relinking.
    recovered = derive_relocations(work / "recovered", llvm, base, clean_symbols)
    def name_to_addresses(symbols, wanted):
        # symbol_table maps address(+thumb bit) -> name; linked_edits wants name -> even address.
        table = {}
        for address, name in symbols.items():
            if address & 1 or name not in wanted:
                continue
            previous = table.setdefault(name, address)
            require(previous == address, "ambiguous symbol address: " + name)
        missing = wanted - set(table)
        require(not missing, "missing targets: " + ", ".join(sorted(missing)))
        return table
    targets = {row["relocation"]["targetSymbol"] for row in recovered if "relocation" in row}
    clean_addresses = name_to_addresses(clean_symbols, targets)
    reproduced = linked_edits(work / "clean-refs", llvm, recovered, clean_addresses)
    require([{key: edit[key] for key in EDIT_KEYS} for edit in reproduced] == base["edits"],
            "relinking does not reproduce the original manifest")

    # Overlay the reviewed R3 card delta and rebuild the module.
    apply_overlay(tree)
    sources = copy.deepcopy(base["sources"])
    for unit in sources:
        if unit["path"] != "@generated-animation":
            unit["sha256"] = digest(tree / unit["path"])
    changed = {unit["path"] for unit, row in zip(sources, base["sources"]) if unit != row}
    require(changed == {"src/dashboard-compat-v1/native.c", "src/dashboard-editor-v1/editor.c",
                        "src/dashboard-editor-v1/editor_native.c"}, "unexpected source changes")
    (work / "bridge").mkdir(parents=True)
    module = build_module.compile_module(llvm, work / "bridge", sources)
    bridge_bytes = (work / "bridge" / "module.bin").stat().st_size
    require(bridge_bytes == len(module), "module size mismatch")
    addresses = symbol_table(work / "bridge" / "module.elf", llvm, targets)
    bridge_addresses = name_to_addresses(addresses, targets)
    edits = linked_edits(work / "lab-refs", llvm, recovered, bridge_addresses)

    estimated = base["apBytes"] - base["moduleBytes"] + ((bridge_bytes + 3) // 4 * 4)
    require(estimated <= 9_600_000, "application payload budget exceeded")

    # Repack the stock archive with the relinked reference words and the new module.
    with zipfile.ZipFile(stock) as archive:
        names = archive.namelist()
        payloads = {name: archive.read(name) for name in names}
    ap_name, index_name = "nuttx_ap.bin", "OtaFileInfo.json"
    original = payloads[ap_name]
    image = bytearray(original[:len(original) - 8])
    for entry in edits:
        start = int(entry["offset"], 16)
        before = bytes.fromhex(entry["before"])
        after = bytes.fromhex(entry["after"])
        require(image[start:start + len(before)] == before and len(before) == len(after),
                "base bytes differ")
        image[start:start + len(before)] = after
    at = (len(original) - 8 + 63) & ~63
    require(at == int(base["moduleVA"], 16) - FLASH, "module boundary")
    image.extend(bytes(at - len(image)))
    image.extend(module)
    image.extend(bytes(-len(image) % 4))
    image.extend(original[-8:])
    for start in build_module.STARTUP_RECORDS:
        require(image[start:start + 12] == original[start:start + 12], "startup records")

    module_sha256 = hashlib.sha256(module).hexdigest()
    spec = copy.deepcopy(base)
    spec.update(archiveName=NAME, release="CROWN-R3-ececwxwv",
                sourceRevision=R2_COMMIT, baseline=base["baseline"],
                baseManifestSHA256=MANIFEST_SHA256,
                moduleBytes=bridge_bytes, moduleSHA256=module_sha256,
                moduleLayout={"bytes": bridge_bytes, "sha256": module_sha256,
                              "entrypoints": {name: hex(addr) for name, addr in sorted(bridge_addresses.items())}},
                edits=edits, apBytes=len(image), apSHA256=hashlib.sha256(image).hexdigest(),
                overlay=EXPECTED, sourceBaseline="1.0.7.15 CROWN2 release directory",
                recoveredRelocations=True)
    for unit in spec["sources"]:
        if unit["path"] != "@generated-animation":
            unit["sha256"] = digest(tree / unit["path"])
    payloads[ap_name] = bytes(image)
    rows = json.loads(payloads[index_name])
    ap_row, = [row for row in rows if row["Name"] == ap_name]
    ap_row.update(Size=len(image), Md5=hashlib.md5(image).hexdigest())
    payloads[index_name] = (json.dumps(rows, indent=2) + "\n").encode()

    staging = work / "review"
    staging.mkdir()
    with zipfile.ZipFile(staging / NAME, "x", compression=zipfile.ZIP_DEFLATED) as archive:
        for name in names:
            info = zipfile.ZipInfo(name, (2026, 12, 18, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, payloads[name], compresslevel=9)
    spec["archiveSHA256"] = digest(staging / NAME)
    write_json(staging / "build-inputs.json", spec)

    # Keep the reference builder checks intact, in an isolated directory with the new manifest.
    validator = work / "validator"
    validator.mkdir()
    shutil.copyfile(BASE_DIR / "build.py", validator / "build.py")
    shutil.copyfile(staging / "build-inputs.json", validator / "build-inputs.json")
    result = run(sys.executable, "-E", validator / "build.py", "--stock", stock, "--audit", staging / NAME,
                 text=True, capture_output=True)
    write_json(staging / "verification.json", json.loads(result.stdout))
    shutil.copytree(staging, output)
    return spec


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--llvm-bin", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    if not __debug__ or args.out.exists():
        parser.error("use normal Python and an absent output directory")
    with tempfile.TemporaryDirectory(prefix="crown-r3-ececwxwv-") as scratch:
        spec = build(Path(scratch), args.llvm_bin.resolve(), args.out.resolve())
        print(json.dumps({key: spec[key] for key in
                          ("archiveName", "release", "moduleBytes", "moduleSHA256", "apBytes",
                           "apSHA256", "archiveSHA256")}, indent=2))
