"""Read-only review of the fixed R3 layout1 lab archive. No builder imports or device I/O."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile

REV = "8dd237b8cc27d98eb666fb8c2ca0845291fca899"
ROOT = Path(__file__).resolve().parents[2]
BASE = "firmware-research/strix-1.0.8.13"
TREE = BASE + "-crown2-r2"
AP = "nuttx_ap.bin"
INDEX = "OtaFileInfo.json"
NAME = "T10813-CROWN-R3-layout1-lab.zip"
MODULE_SHA = "9c007c1a24e889525dd7f2c55827435d2aaba4992efd983c9a89ee14d543b619"
# Freeze the first reproducible offline comparison vector independently of the supplied sidecars.
PINS = {
    "build-inputs.json": "7d66112d707a33d48d40ff84dc978129031c078ce2688ada629515d169dd6976",
    "verification.json": "940dda3bb95af40eab4c8aa043390c4f382af309aed4de1bb601b3ae9dd0fd61",
    "T10813-CROWN-R3-layout1-lab.zip": "3d6343ac75b41834ee969cdfeb550988789cc5e19b256d1caac71f0937d25dec",
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def git(path):
    return subprocess.check_output(["git", "show", REV + ":" + path], cwd=ROOT)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def archive(data):
    require(len(data) < 32000000, "ZIP file too large")
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        entries = z.infolist()
        require(len(entries) == len(set(z.namelist())) == 24, "wrong archive inventory")
        require(sum(e.file_size for e in entries) < 32000000, "ZIP data too large")
        require(all(not e.is_dir() and not e.flag_bits & 1 and (e.external_attr >> 28) != 10
                    and e.filename == Path(e.filename).name and not e.filename.startswith(".")
                    for e in entries), "invalid ZIP entry")
        files = {entry.filename: z.read(entry) for entry in entries}
    rows = json.loads(files[INDEX])
    require(len(rows) == 23 and {row["Name"] for row in rows} == set(files) - {INDEX}, "payload list mismatch")
    for row in rows:
        obj = files[row["Name"]]
        require(len(obj) == row["Size"] and hashlib.md5(obj).hexdigest() == row["Md5"], "payload integrity")
    return files, rows


def decode(llvm, tmp, data, address):
    (tmp / "ref.bin").write_bytes(data)
    subprocess.run([llvm / "llvm-objcopy", "-I", "binary", "-O", "elf32-littlearm", "-B", "arm",
                    "--rename-section", ".data=.text,alloc,load,readonly,code,contents",
                    "ref.bin", "ref.elf"], cwd=tmp, check=True)
    listing = subprocess.check_output([llvm / "llvm-objdump", "-D", "-j", ".text",
                                       "--triple=thumbv8m.main-none-eabi", f"--adjust-vma={address}",
                                       "ref.elf"], cwd=tmp, text=True)
    match = re.search(rf"(?m)^\s*{address:x}:\s+[0-9a-f]{{4}}\s+[0-9a-f]{{4}}\s+(bl|b\.w)\s+0x([0-9a-f]+)\b", listing)
    require(match, "reference not recognized")
    return match[1].upper(), int(match[2], 16)


def audit(directory, llvm):
    for name, expected in PINS.items():
        path = directory / name
        require(not path.is_symlink() and path.is_file() and path.stat().st_size < 32000000, "invalid artifact")
        require(sha(path.read_bytes()) == expected, f"identity mismatch for {name}")
    raw = git(TREE + "/build-inputs.json")
    require(sha(raw) == "5347a77cde7b414e72be4f5c5a80e128750b827a9dda134224c9068377cfec19", "reference manifest")
    base = json.loads(raw)
    stock_bytes = git(BASE + "/stock/Strix-OS-public-ip-gqeiolgn-original-10813.zip")
    require(sha(stock_bytes) == base["stockSHA256"], "reference ZIP")
    stock, original = archive(stock_bytes)
    spec = json.loads((directory / "build-inputs.json").read_bytes())
    receipt = json.loads((directory / "verification.json").read_bytes())
    require(spec["archiveName"] == NAME and spec["release"] == "CROWN-R3-layout1" and
            spec["sourceRevision"] == REV and spec["baseline"] == base["baseline"], "identity mismatch")
    require(spec["stockSHA256"] == base["stockSHA256"] and spec["stockAPSHA256"] == base["stockAPSHA256"]
            == sha(stock[AP]), "stock mismatch")
    for name in ("r2.patch", "cards.h"):
        require(sha(Path(__file__).with_name(name).read_bytes()) == spec["overlay"][name], "overlay drift")
    require(len(spec["sources"]) == 51 and [r["path"] for r in spec["sources"]] ==
            [r["path"] for r in base["sources"]], "source list mismatch")
    changed = {x["path"] for x, y in zip(spec["sources"], base["sources"]) if x != y}
    require(changed == {"src/dashboard-compat-v1/native.c", "src/dashboard-editor-v1/editor.c",
                        "src/dashboard-editor-v1/editor_native.c"}, "source changes mismatch")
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
            len(ap) == spec["apBytes"] == receipt["apBytes"] == 9470088, "application identity")
    offset = (len(stock[AP]) - 8 + 63) & ~63
    require(spec["moduleVA"] == base["moduleVA"] and offset == int(base["moduleVA"], 16) - 0x10190000,
            "module boundary")
    layout = spec["moduleLayout"]
    require(len(ap) == offset + layout["bytes"] + 8 and layout["bytes"] == spec["moduleBytes"] == 88320,
            "unexpected module length")
    require(sha(ap[offset:-8]) == MODULE_SHA == layout["sha256"] == spec["moduleSHA256"] == receipt["moduleSHA256"],
            "R3 module mismatch")
    require(ap[-8:] == stock[AP][-8:] and not any(ap[len(stock[AP])-8:offset]), "trailer or padding")
    require(all(ap[p:p+12] == stock[AP][p:p+12] for p in (0x408,0x414,0x574,0x580,0x58c,0x5a0,0x674)),
            "startup records")
    link = git(TREE + "/link.ld").decode()
    symbols = json.loads(git("work/port-10813/verified_170_symbols.json"))
    declared = dict(re.findall(r"(?m)^([A-Za-z_]\w*)\s*=\s*(0x[0-9a-fA-F]+);", link))
    require(len(symbols) == 170 and all(int(declared.get(k, "-1"),16) == (int(v,16) if isinstance(v,str) else v)
                                        for k,v in symbols.items()), "link symbol mismatch")
    targets = {k: int(v,16) for k,v in layout["entrypoints"].items()}
    require(set(targets) == set(base["moduleLayout"]["entrypoints"]) and len(set(targets.values())) == 23,
            "entry inventory mismatch")
    restored = bytearray(ap[:len(stock[AP])-8] + ap[-8:])
    require(len(spec["edits"]) == len(base["edits"]) == 25, "edit count")
    refs = []
    with tempfile.TemporaryDirectory(prefix="r3-audit-ref-") as temp:
        for current, old in zip(spec["edits"], base["edits"]):
            require(dict(current, after=old["after"]) == old, "unauthorized edit scope")
            pos = int(old["offset"], 16)
            before = bytes.fromhex(old["before"])
            observed = ap[pos:pos + len(before)]
            require(observed == bytes.fromhex(current["after"]) and before == stock[AP][pos:pos+len(before)],
                    "edit bytes")
            restored[pos:pos+len(before)] = before
            if "relocation" not in old:
                require(current == old, "non-reference changed")
                continue
            ref = old["relocation"]
            kind, destination = decode(llvm, Path(temp), observed[:4], 0x10190000 + pos)
            require(kind == ref["kind"] and destination == targets[ref["targetSymbol"]] and
                    observed[4:] == bytes.fromhex(old["after"])[4:], "misdirected reference")
            refs.append(ref["targetSymbol"])
    require(len(refs) == 24 and set(refs) == set(targets), "incomplete reference coverage")
    require(sum(i["after"] != j["after"] for i, j in zip(spec["edits"], base["edits"])) == 23,
            "unexpected number of changed references")
    require(restored == stock[AP], "could not reconstruct original AP")
    return dict(verified=True, release=spec["release"], archiveSHA256=sha(data), apSHA256=sha(ap),
                moduleSHA256=MODULE_SHA, apBytes=len(ap), remainingBytes=9600000-len(ap),
                archiveEntries=len(files), manifestRows=len(rows), unchangedPayloads=22,
                linkSymbols=len(symbols), references=len(refs), distinctTargets=len(set(refs)),
                edits=25, startupRecords=7, reconstructedStockSHA256=sha(restored),
                deviceIO=False, installed=False, recoveryVerified=False, authorizedForInstall=False)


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
