"""Compare a clean R2 build and the bridge overlay without generating an OTA."""
import argparse
import hashlib
import json
import tempfile
from pathlib import Path
from verify import HERE, REV, apply_overlay, run, snapshot, compile_arm


MANIFEST_SHA256 = "5347a77cde7b414e72be4f5c5a80e128750b827a9dda134224c9068377cfec19"


def validate_manifest(raw):
    if hashlib.sha256(raw).hexdigest() != MANIFEST_SHA256:
        raise ValueError("Unexpected T10813 R2 manifest identity")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def link(tree, spec, out, llvm):
    compile_arm(tree, spec, out, clang=llvm / "clang")
    objects = [out / f"{i}.o" for i in range(len(spec["sources"]))]
    elf, binary = out / "module.elf", out / "module.bin"
    run(llvm / "ld.lld", "--fatal-warnings", "--no-undefined", "-e", "m8_hook_ctor",
        "-T", tree / "link.ld", *objects, "-o", elf)
    if run(llvm / "llvm-nm", "-u", elf, capture_output=True).stdout.strip():
        raise ValueError("Unexpected undefined symbols")
    run(llvm / "llvm-objcopy", "-O", "binary", elf, binary)
    symbols = run(llvm / "llvm-nm", "--defined-only", elf, capture_output=True, text=True).stdout
    addresses = {}
    for row in symbols.splitlines():
        parts = row.split()
        if len(parts) == 3 and parts[2] in spec["moduleLayout"]["entrypoints"]:
            if parts[2] in addresses or parts[1] not in ("T", "t"):
                raise ValueError("Duplicate or non-code entry point")
            addresses[parts[2]] = int(parts[0], 16)
    if set(addresses) != set(spec["moduleLayout"]["entrypoints"]):
        raise ValueError("Missing entry points")
    return binary.stat().st_size, digest(binary), addresses


def check_layout(spec, size, addresses):
    """Audit the manifest against symbol observations. Do not generate edits or an OTA."""
    original = spec["moduleLayout"]["entrypoints"]
    if (len(original) != 23 or set(addresses) != set(original) or
            spec["moduleLayout"]["bytes"] != spec["moduleBytes"] or
            spec["moduleLayout"]["sha256"] != spec["moduleSHA256"]):
        raise ValueError("Inconsistent baseline manifest")
    base = int(spec["moduleVA"], 16)
    if size <= 0 or base % 64 or len(set(addresses.values())) != len(addresses):
        raise ValueError("Invalid module placement or duplicate entry point")
    if any(addr % 2 or not base <= addr < base + size for addr in addresses.values()):
        raise ValueError("Entry point outside linked module")
    edits = spec["edits"]
    if len(edits) != 25 or len({int(e["offset"], 16) for e in edits}) != 25:
        raise ValueError("Unexpected or repeated edit location")
    refs = []
    counts = {name: 0 for name in original}
    for index, edit in enumerate(edits, 1):
        if "relocation" not in edit:
            if edit["name"] != "ce_monitor_allocation":
                raise ValueError("Unknown non-reference edit")
            continue
        r = edit["relocation"]
        target = r["targetSymbol"]
        if r["kind"] not in ("BL", "B.W") or target not in original:
            raise ValueError("Unexpected reference layout")
        counts[target] += 1
        refs.append({"manifestIndex": index, "name": edit["name"], "kind": r["kind"],
                     "target": target, "targetMoved": addresses[target] != int(original[target], 16)})
    if len(refs) != 24 or not all(counts.values()) or counts.get("m8_hook_hide") != 2:
        raise ValueError("Reference coverage mismatch")
    entries = [{"name": name, "moved": addresses[name] != int(original[name], 16),
                "referenceCount": counts[name]} for name in sorted(original)]
    return {"entrypoints": entries, "references": refs,
            "nonReferenceEdits": [e["name"] for e in edits if "relocation" not in e],
            "verifiedScope": "linked symbols and manifest associations only",
            "candidateBytesVerified": False, "deviceVerified": False}


def verify(llvm):
    version = run(llvm / "clang", "--version", capture_output=True, text=True).stdout.splitlines()[0]
    if "19.1.5" not in version:
        raise ValueError("Expected LLVM-ET-Arm 19.1.5")
    with tempfile.TemporaryDirectory(prefix="cheater-link-") as tmp:
        work = Path(tmp)
        tree, spec = snapshot(work, overlay=False)
        validate_manifest((tree / "build-inputs.json").read_bytes())
        baseline, test = work / "clean", work / "bridge"
        baseline.mkdir()
        test.mkdir()
        size, sha, addresses = link(tree, spec, baseline, llvm)
        expected = {k: int(v, 16) for k, v in spec["moduleLayout"]["entrypoints"].items()}
        if size != spec["moduleBytes"] or sha != spec["moduleSHA256"] or addresses != expected:
            raise ValueError(f"Unmodified R2 reproducibility failed: {size} bytes, {sha}")
        clean = check_layout(spec, size, addresses)
        if any(row["targetMoved"] for row in clean["references"]):
            raise ValueError("Original reference mismatch")
        apply_overlay(tree)
        new_size, new_sha, new_addresses = link(tree, spec, test, llvm)
        detail = check_layout(spec, new_size, new_addresses)
        changed_refs = sum(row["targetMoved"] for row in detail["references"])
        estimated_ap = spec["apBytes"] - size + ((new_size + 3) // 4 * 4)
        if estimated_ap > 9_600_000:
            raise ValueError("Application payload budget exceeded")
        return {"baseline": spec["baseline"], "sourceRevision": REV, "compiler": version,
                "baselineModule": {"bytes": size, "sha256": sha, "exact": True},
                "bridgeModule": {"bytes": new_size, "sha256": new_sha,
                                 "patchSHA256": digest(HERE / "r2.patch"), "headerSHA256": digest(HERE / "cards.h")},
                "compiledUnitsPerBuild": len(spec["sources"]), "entrypointCount": len(expected),
                "movedEntrypoints": sum(row["moved"] for row in detail["entrypoints"]),
                "manifestSHA256": digest(tree / "build-inputs.json"), "layoutReview": detail,
                "referencesRequiringRelocation": changed_refs,
                "estimatedApplicationBytes": estimated_ap, "budgetRemaining": 9_600_000 - estimated_ap,
                "deviceIO": False, "otaCreated": False}


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Use Python without -O")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--llvm-bin", type=Path, required=True)
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    payload = json.dumps(verify(args.llvm_bin.resolve()), indent=2) + "\n"
    print(payload, end="")
    if args.report:
        with args.report.open("x") as report:
            report.write(payload)
