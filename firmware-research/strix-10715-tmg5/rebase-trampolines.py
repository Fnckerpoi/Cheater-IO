#!/usr/bin/env python3
"""Rebase pinned AP branch patches to an edited, symbol-verified module ELF."""
import argparse
import hashlib
import json
import struct
from pathlib import Path

def symbols(path):
    by_address = {}
    for line in Path(path).read_text(encoding="ascii").splitlines():
        fields = line.split()
        if len(fields) != 3:
            continue
        try:
            address = int(fields[0], 16) & ~1
        except ValueError:
            continue
        by_address.setdefault(address, []).append(fields[2])
    return by_address

def decode(data, offset):
    if len(data) < 4:
        return None
    h1, h2 = struct.unpack("<HH", data[:4])
    pc = 0x10190000 + offset + 4
    if h1 & 0xF800 == 0xF000 and h2 & 0xD000 == 0xD000:
        kind = "BL"
    elif h1 & 0xF800 == 0xF000 and h2 & 0x9000 == 0x9000:
        kind = "B.W"
    else:
        return None
    sign = h1 >> 10 & 1
    imm10 = h1 & 0x3FF
    j1, j2 = h2 >> 13 & 1, h2 >> 11 & 1
    imm11 = h2 & 0x7FF
    i1, i2 = 1 ^ (j1 ^ sign), 1 ^ (j2 ^ sign)
    displacement = sign << 24 | i1 << 23 | i2 << 22 | imm10 << 12 | imm11 << 1
    if sign:
        displacement -= 1 << 25
    return pc + displacement, kind

def encode(kind, offset, target):
    pc = 0x10190000 + offset + 4
    displacement = target - pc
    if displacement & 1 or not -(1 << 24) <= displacement < (1 << 24):
        raise ValueError(f"branch out of range/alignment: {kind} at {offset:#x} to {target:#x}")
    bits = displacement & 0x1FFFFFF
    sign = bits >> 24 & 1
    i1, i2 = bits >> 23 & 1, bits >> 22 & 1
    j1, j2 = 1 ^ (i1 ^ sign), 1 ^ (i2 ^ sign)
    h1 = 0xF000 | sign << 10 | (bits >> 12 & 0x3FF)
    h2 = (0xD000 if kind == "BL" else 0x9000) | j1 << 13 | j2 << 11 | (bits >> 1 & 0x7FF)
    return struct.pack("<HH", h1, h2)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--baseline-symbols", type=Path, required=True)
    parser.add_argument("--edited-symbols", type=Path, required=True)
    parser.add_argument("--module", type=Path, required=True)
    args = parser.parse_args()
    base, edited = symbols(args.baseline_symbols), symbols(args.edited_symbols)
    spec = json.loads(args.manifest.read_text(encoding="utf-8"))
    edits, report = [], []
    for edit in spec["edits"]:
        old = bytes.fromhex(edit["after"])
        decoded = decode(old, int(edit["offset"], 16))
        if decoded is None:
            if len(old) >= 4:
                raise ValueError(f"unrecognized replacement instruction: {edit['name']}")
            edits.append(edit)
            continue
        target, kind = decoded
        matches = base.get(target & ~1, [])
        if len(matches) != 1:
            raise ValueError(f"baseline target {target:#x} has {len(matches)} symbols for {edit['name']}: {matches}")
        symbol = matches[0]
        new_matches = [(address, names) for address, names in edited.items() if symbol in names]
        if len(new_matches) != 1:
            raise ValueError(f"edited symbol {symbol} has {len(new_matches)} definitions")
        new_target = new_matches[0][0] | (target & 1)
        rebased = encode(kind, int(edit["offset"], 16), new_target) + old[4:]
        check = decode(rebased, int(edit["offset"], 16))
        if check != (new_target, kind):
            raise ValueError(f"round-trip branch mismatch for {edit['name']}: {check}")
        new_edit = dict(edit, after=rebased.hex(), relocation={"targetSymbol": symbol, "kind": kind})
        edits.append(new_edit)
        report.append({"name": edit["name"], "offset": edit["offset"], "targetSymbol": symbol,
                       "kind": kind, "oldTarget": f"0x{target:08x}",
                       "newTarget": f"0x{new_target:08x}", "oldAfter": edit["after"],
                       "newAfter": rebased.hex()})
    expected = 24 if spec.get("revision") == "CROWN2-R2" else 26
    if len(report) != expected:
        raise ValueError(f"expected {expected} verified branch relocations, got {len(report)}")
    spec["baselineArchiveSHA256"] = spec["archiveSHA256"]
    spec["archiveSHA256"] = None
    spec["apSHA256"] = None
    module = args.module.read_bytes()
    spec["moduleBytes"] = len(module)
    spec["apBytes"] = (int(spec["moduleVA"], 16) - 0x10190000 + len(module) + 3) // 4 * 4 + 8
    spec["moduleSHA256"] = hashlib.sha256(module).hexdigest()
    spec["edits"] = edits
    args.manifest.write_text(json.dumps(spec, indent=2) + "\n", encoding="utf-8")
    report_path = args.manifest.parent.parent / "relocation-report.json"
    report_path.write_text(json.dumps({"verifiedBranches": report, "nonBranchEdits": [e["name"] for e in edits if "relocation" not in e]}, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"verifiedBranchCount": len(report), "nonBranchEdits": [e["name"] for e in edits if "relocation" not in e], "moduleBytes": len(module), "moduleSHA256": spec["moduleSHA256"], "report": str(report_path)}, indent=2))

if __name__ == "__main__":
    main()
