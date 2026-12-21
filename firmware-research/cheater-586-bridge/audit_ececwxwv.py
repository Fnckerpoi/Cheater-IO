"""Read-only review of the CROWN-R3 ececwxwv candidate. No builder imports or device I/O.

References are taken from git commit 884371d51156cff09d91410c28abf8b481cbe1b8 (published
ececwxwv baseline) and git commit 8dd237b8cc27d98eb666fb8c2ca0845291fca899 (R2 tree used
by the overlay), never from the working tree. Artifact pins are frozen after the first
reproducible build."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile

from audit_candidate import decode, require

BASE_COMMIT = "884371d51156cff09d91410c28abf8b481cbe1b8"
R2_COMMIT = "8dd237b8cc27d98eb666fb8c2ca0845291fca899"
ROOT = Path(__file__).resolve().parents[2]
BASE = "firmware-research/strix-1.0.7.15"
R2TREE = "firmware-research/strix-1.0.8.13-crown2-r2"
AP = "nuttx_ap.bin"
INDEX = "OtaFileInfo.json"
NAME = "T10813-CROWN-R3-ececwxwv-lab.zip"
MODULE_BYTES = 204672
OVERLAY_FILES = {"src/dashboard-compat-v1/native.c",
                 "src/dashboard-editor-v1/editor.c",
                 "src/dashboard-editor-v1/editor_native.c"}
MANIFEST_SHA = "856b176d18d526f029d833df4646ebc75034b7f2c8eb9601d12a83c85f8b9d0d"
STOCK_SHA = "6f5ca527bafa43d0322bc32fe9263c1c0374dec0c974fb2a153146a134c6dab0"
# Frozen after the first reproducible offline build; refuse to run until then.
PINS = {
    "T10813-CROWN-R3-ececwxwv-lab.zip":
        "3096f64ffc1593861e7e35f21bc3a6ce2d7fb100660e15cef8afda9591a38e27",
    "build-inputs.json":
        "8bb1a008b8e761daf3eabc29493b7afd46e9f99b984c43b0007bc110cd0538c6",
    "verification.json":
        "9a29b0346dfdcfe441db48612336162aeca13280c7e5cf911f95c98417ef99e8",
}


def git(path, rev=BASE_COMMIT):
    return subprocess.check_output(["git", "show", rev + ":" + path], cwd=ROOT)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def archive(data):
    require(len(data) < 32000000, "ZIP file too large")
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        entries = z.infolist()
        require(len(entries) == len(set(z.namelist())) == 20, "wrong archive inventory")
        require(sum(e.file_size for e in entries) < 32000000, "ZIP data too large")
        require(all(not e.is_dir() and not e.flag_bits & 1 and (e.external_attr >> 28) != 10
                    and e.filename == Path(e.filename).name and not e.filename.startswith(".")
                    for e in entries), "invalid ZIP entry")
        files = {entry.filename: z.read(entry) for entry in entries}
    rows = json.loads(files[INDEX])
    require(len(rows) == 19 and {row["Name"] for row in rows} == set(files) - {INDEX}, "payload list mismatch")
    for row in rows:
        obj = files[row["Name"]]
        require(len(obj) == row["Size"] and hashlib.md5(obj).hexdigest() == row["Md5"], "payload integrity")
    return files, rows


def patched_overlay_sha(rel):
    """Rebuild one overlay target from the pristine R2 tree plus r2.patch and hash it."""
    with tempfile.TemporaryDirectory(prefix="r3-audit-overlay-") as temp:
        work = Path(temp)
        for item in sorted(OVERLAY_FILES):
            (work / Path(item).parent).mkdir(parents=True, exist_ok=True)
            (work / item).write_bytes(git(R2TREE + "/" + item, R2_COMMIT))
        patch = Path(__file__).with_name("r2.patch").read_bytes()
        subprocess.run(["patch", "-p1", "--silent", "--no-backup-if-mismatch"], input=patch, cwd=work,
                       check=True)
        return sha((work / rel).read_bytes())


EDITOR_H_SHA256 = "6ede2091193a48dd51059c04bb7069cb396ec9bf7c8055e8f63e18a71f62d95c"


def decode_instruction(llvm, tmp, data, address):
    # Read-only single-instruction probe used to prove short edits carry no reference.
    (tmp / "probe.bin").write_bytes(data)
    subprocess.run([str(llvm / "llvm-objcopy"), "-I", "binary", "-O", "elf32-littlearm", "-B", "arm",
                    "--rename-section", ".data=.text,alloc,load,readonly,code,contents",
                    "probe.bin", "probe.elf"], cwd=tmp, check=True)
    listing = subprocess.check_output([str(llvm / "llvm-objdump"), "-D", "-j", ".text",
                                       "--triple=thumbv8m.main-none-eabi", f"--adjust-vma={address:#x}",
                                       "probe.elf"], cwd=tmp, text=True)
    match = re.search(rf"(?m)^\s*{address:x}:\s+[0-9a-f]{{4}}(?:\s+[0-9a-f]{{4}})?\s+(\S+)\s*(.*)$", listing)
    require(match, "instruction not recognized")
    return match[1], match[2]


def audit(directory, llvm):
    require(PINS, "artifact pins not frozen yet")
    for name, expected in PINS.items():
        path = directory / name
        require(not path.is_symlink() and path.is_file() and path.stat().st_size < 32000000, "invalid artifact")
        require(sha(path.read_bytes()) == expected, f"identity mismatch for {name}")
    raw = git(BASE + "/build-inputs.json")
    require(sha(raw) == MANIFEST_SHA, "reference manifest")
    base = json.loads(raw)
    stock_bytes = git(BASE + "/stock/Strix-OS-1.0.7.15-original.zip")
    require(sha(stock_bytes) == STOCK_SHA == base["stockSHA256"], "reference ZIP")
    stock, original = archive(stock_bytes)
    spec = json.loads((directory / "build-inputs.json").read_bytes())
    receipt = json.loads((directory / "verification.json").read_bytes())
    require(spec["archiveName"] == NAME and spec["release"] == "CROWN-R3-ececwxwv" and
            spec["sourceRevision"] == R2_COMMIT and spec["baseline"] == base["baseline"], "identity mismatch")
    require(spec["stockSHA256"] == base["stockSHA256"] and spec["stockAPSHA256"] == base["stockAPSHA256"]
            == sha(stock[AP]), "stock mismatch")
    for name in ("r2.patch", "cards.h"):
        require(sha(Path(__file__).with_name(name).read_bytes()) == spec["overlay"][name], "overlay drift")
    # cards.h resolves "editor.h" locally; both bases must ship the identical header.
    require(sha(git(R2TREE + "/src/dashboard-editor-v1/editor.h", R2_COMMIT)) ==
            sha(git(BASE + "/src/dashboard-editor-v1/editor.h")) == EDITOR_H_SHA256, "editor.h drift")
    require(len(spec["sources"]) == len(base["sources"]) == 88 and
            [r["path"] for r in spec["sources"]] == [r["path"] for r in base["sources"]], "source list mismatch")
    changed = {x["path"] for x, y in zip(spec["sources"], base["sources"]) if x != y}
    require(changed == OVERLAY_FILES, "source changes mismatch")
    for row in spec["sources"]:
        if row["path"] in OVERLAY_FILES:
            require(sha(git(BASE + "/" + row["path"])) != row["sha256"], "overlay target unchanged")
            require(patched_overlay_sha(row["path"]) == row["sha256"], "overlay result mismatch")
    candidate = directory / NAME
    require(candidate.stat().st_size < 32000000, "candidate too large")
    data = candidate.read_bytes()
    require(sha(data) == spec["archiveSHA256"] == receipt["archiveSHA256"], "candidate ZIP hash")
    files, rows = archive(data)
    require(list(files) == list(stock), "ZIP names or order")
    require(all(files[k] == stock[k] for k in stock if k not in (INDEX, AP)), "non-AP change")
    ap = files[AP]
    expected = [dict(r, Size=len(ap), Md5=hashlib.md5(ap).hexdigest()) if r["Name"] == AP else r for r in original]
    require(rows == expected, "unexpected manifest change")
    require(sha(ap) == spec["apSHA256"] == receipt["apSHA256"] and
            len(ap) == spec["apBytes"] == receipt["apBytes"], "application identity")
    offset = (len(stock[AP]) - 8 + 63) & ~63
    require(spec["moduleVA"] == base["moduleVA"] and offset == int(base["moduleVA"], 16) - 0x10190000,
            "module boundary")
    layout = spec["moduleLayout"]
    require(len(ap) == offset + layout["bytes"] + 8 and layout["bytes"] == spec["moduleBytes"],
            "unexpected module length")
    require(sha(ap[offset:offset + layout["bytes"]]) == layout["sha256"] == spec["moduleSHA256"]
            == receipt["moduleSHA256"], "module digest mismatch")
    require(ap[-8:] == stock[AP][-8:] and not any(ap[len(stock[AP])-8:offset]), "trailer or padding")
    require(all(ap[p:p+12] == stock[AP][p:p+12] for p in (0x408,0x414,0x574,0x580,0x58c,0x5a0,0x674)),
            "startup records")
    # Unlike the R2 manifest, the ececwxwv baseline carries no moduleLayout; the
    # candidate must instead prove every entrypoint is a module-internal address.
    module_va = int(base["moduleVA"], 16)
    targets = {k: int(v, 16) for k, v in layout["entrypoints"].items()}
    require(targets and all(module_va <= v < module_va + layout["bytes"] for v in targets.values()),
            "entrypoint outside module")
    restored = bytearray(ap[:len(stock[AP])-8] + ap[-8:])
    require(len(spec["edits"]) == len(base["edits"]) == 27, "edit count")
    refs = []
    with tempfile.TemporaryDirectory(prefix="r3-audit-ref-") as temp:
        for current, old in zip(spec["edits"], base["edits"]):
            # "after" is verified against the image below; scope compares the rest.
            require({key: (old[key] if key == "after" else current[key])
                     for key in ("name", "offset", "before", "after")} == old,
                    "unauthorized edit scope")
            ref = current.get("relocation")
            pos = int(old["offset"], 16)
            before = bytes.fromhex(old["before"])
            observed = ap[pos:pos + len(before)]
            require(observed == bytes.fromhex(current["after"]) and before == stock[AP][pos:pos+len(before)],
                    "edit bytes")
            restored[pos:pos+len(before)] = before
            if ref:
                require(ref["kind"] in ("BL", "B.W") and ref["targetSymbol"] in targets,
                        "unexpected recovered reference")
                require(len(before) >= 4, "short reference edit")
                kind, destination = decode(llvm, Path(temp), observed[:4], 0x10190000 + pos)
                require(kind == ref["kind"] and destination == targets[ref["targetSymbol"]],
                        "misdirected reference")
                refs.append(ref["targetSymbol"])
            else:
                # A fixed patch must prove it carries no branch or PC-relative reference.
                require(len(before) < 4, "long edit without reference")
                mnemonic, operands = decode_instruction(llvm, Path(temp), observed,
                                                        0x10190000 + pos)
                no_reference = {"b", "bl", "blx", "cbz", "cbnz", "tbb", "tbh"}
                require(mnemonic not in no_reference and "[pc" not in operands,
                        f"unflagged reference in fixed edit: {old['name']} {mnemonic}")
    require(set(refs) == set(targets), "incomplete reference coverage")
    changed_refs = sum(i["after"] != j["after"] for i, j in zip(spec["edits"], base["edits"]))
    require(changed_refs >= 1, "no references re-targeted")
    require(restored == stock[AP], "could not reconstruct original AP")
    return dict(verified=True, release=spec["release"], archiveSHA256=sha(data), apSHA256=sha(ap),
                moduleSHA256=spec["moduleSHA256"], apBytes=len(ap), remainingBytes=9600000-len(ap),
                archiveEntries=len(files), manifestRows=len(rows), unchangedPayloads=18,
                references=len(refs), distinctTargets=len(set(refs)), fixedPatches=27-len(refs),
                retargeted=changed_refs, edits=27, startupRecords=7, overlayRebuilt=True,
                reconstructedStockSHA256=sha(restored),
                deviceIO=False, installed=False, recoveryVerified=False, installationReadinessVerified=False)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--llvm-bin", required=True, type=Path)
    args = parser.parse_args()
    result = audit(args.directory, args.llvm_bin.resolve())
    prior = args.directory / "independent-verification.json"
    if prior.exists():
        require(json.loads(prior.read_bytes()) == result, "independent receipt mismatch")
    print(json.dumps(result, indent=2))
