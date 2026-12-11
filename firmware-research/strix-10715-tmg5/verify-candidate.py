#!/usr/bin/env python3
"""Offline verify the built CROWN2 menu candidate against pinned inputs."""
import argparse
import hashlib
import json
from pathlib import Path
import zipfile

AP = "nuttx_ap.bin"
MANIFEST = "OtaFileInfo.json"
FLASH = 0x10190000
STARTUP = (0x408, 0x414, 0x574, 0x580, 0x58c, 0x5a0, 0x674)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stock", type=Path, required=True)
    parser.add_argument("--candidate", type=Path, required=True)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--relocations", type=Path, required=True)
    args = parser.parse_args()
    spec = json.loads(args.manifest.read_text(encoding="utf-8"))
    stock_bytes = args.stock.read_bytes()
    candidate_bytes = args.candidate.read_bytes()
    assert sha(stock_bytes) == spec["stockSHA256"]
    assert sha(candidate_bytes) == spec["archiveSHA256"]
    with zipfile.ZipFile(args.stock) as old_zip, zipfile.ZipFile(args.candidate) as new_zip:
        old_names, new_names = old_zip.namelist(), new_zip.namelist()
        assert len(old_names) == len(set(old_names)) == 20
        assert new_names == old_names
        old, new = {n: old_zip.read(n) for n in old_names}, {n: new_zip.read(n) for n in new_names}
    rows = json.loads(new[MANIFEST])
    assert len(rows) == 19 and {r["Name"] for r in rows} == set(new) - {MANIFEST}
    for row in rows:
        body = new[row["Name"]]
        assert len(body) == row["Size"]
        assert hashlib.md5(body).hexdigest() == row["Md5"]
    changed = [n for n in old if old[n] != new[n]]
    assert changed == [AP, MANIFEST] or set(changed) == {AP, MANIFEST}
    assert sum(old[n] == new[n] for n in old if n not in (AP, MANIFEST)) == 18
    image = new[AP]
    assert len(image) == spec["apBytes"] and sha(image) == spec["apSHA256"]
    assert len(image) <= 9_600_000
    module_start = int(spec["moduleVA"], 16) - FLASH
    module = image[module_start:module_start + spec["moduleBytes"]]
    assert len(module) == spec["moduleBytes"] and sha(module) == spec["moduleSHA256"]
    stock_ap = old[AP]
    for row in spec["edits"]:
        offset = int(row["offset"], 16)
        before, after = bytes.fromhex(row["before"]), bytes.fromhex(row["after"])
        assert stock_ap[offset:offset + len(before)] == before
        assert image[offset:offset + len(after)] == after
    for offset in STARTUP:
        assert image[offset:offset + 12] == stock_ap[offset:offset + 12]
    relocation = json.loads(args.relocations.read_text(encoding="utf-8"))
    r2 = spec.get("revision") == "CROWN2-R2"
    branches = relocation["verifiedBranches"]
    assert len(branches) == (24 if r2 else 26)
    assert len(spec["edits"]) == len(branches) + 1
    assert relocation["nonBranchEdits"] == ["ce_monitor_allocation"]
    assert {(row["offset"], row["newAfter"], row["targetSymbol"]) for row in branches} == {
        (row["offset"], row["after"], row["relocation"]["targetSymbol"])
        for row in spec["edits"] if "relocation" in row
    }
    if r2:
        for offset in (0x446e30, 0x456e9a):
            assert image[offset:offset + 4] == stock_ap[offset:offset + 4]
    source = args.source
    catalog = (source / "src/menu_catalog.c").read_text(encoding="utf-8")
    focus = (source / "src/focus-v1/focus_menu.c").read_text(encoding="utf-8")
    assert "(TIO107Choice){TIO_SLOT_APPS, -1}" in catalog
    assert "TIO107_STOCK_APPS; item < TIO107_WORKPAL" not in catalog
    assert '"录音","实时字幕","实时提示","待办","原厂导航","提词器","全天智记","勿扰模式"' in focus
    assert 'item == TIO_SLOT_APPS ? "我的应用"' in focus
    brand = "CheaterIO" if r2 else "Cheater IO"
    assert f'api->text_static(api->ctx,v->brand,"{brand}")' in focus
    assert brand.encode() + b"\0" in module
    assert 'api->text_static(v->api.ctx,v->brand,"Turbo IO")' not in focus
    print(json.dumps({"passed": True, "stockSHA256": sha(stock_bytes), "baselineCandidateSHA256": spec["inputCandidateSHA256"], "archiveSHA256": sha(candidate_bytes), "archiveBytes": len(candidate_bytes), "archiveEntries": len(new), "changedMembers": changed, "unchangedNonAPPayloads": 18, "apBytes": len(image), "apSHA256": sha(image), "moduleBytes": len(module), "moduleSHA256": sha(module), "checkedAPEdits": len(spec["edits"]), "verifiedBranches": len(branches), "preservedStartupRecords": len(STARTUP), "deviceIO": False}, indent=2))

if __name__ == "__main__":
    main()
