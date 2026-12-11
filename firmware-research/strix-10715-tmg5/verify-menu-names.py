"""Check the CROWN2-R2 menu and application entry points in the actual AP module."""
import argparse
import subprocess
import tempfile
import zipfile
from pathlib import Path


REMOVED = {
    "显示测试": "tdp_native_open",
    "网易云音乐": "tm_slot_open",
    "微信读书": "wr_slot_open",
    "番茄时钟": "tf_slot_open",
    "滴滴出行": "dr_slot_open",
    "情境英语": "ce_slot_open",
    "Dots": "dots_slot_open",
    "遥控拍照": "tc_slot_open",
}
REMOVED_SUPPORT = {"ta_asset", "tdp_native_file_receive", "tc_begin", "tc_chunk", "tc_commit",
                   "tc_quantize", "tc_decompress", "ce_head_notify_entry", "dots_link_notify",
                   "ce_native_head_observe", "ce_serial_head_ops", "ce_serial_available"}
REQUIRED = {"tap_service_open", "tap_service_file", "tap_service_event", "media_message",
            "ti_control_decode", "ti_acquire_start", "ce_serial_foreign", "ti_rpmsg_observe",
            "fm107_confirm", "fm107_wheel", "tdc107_query_widgets"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate", type=Path, required=True)
    parser.add_argument("--elf", type=Path, required=True)
    parser.add_argument("--llvm-bin", type=Path, required=True)
    args = parser.parse_args()
    with zipfile.ZipFile(args.candidate) as archive:
        ap = archive.read("nuttx_ap.bin")
    objcopy = args.llvm_bin / "llvm-objcopy"
    with tempfile.TemporaryDirectory() as work:
        module_file = Path(work) / "module.bin"
        subprocess.run([objcopy, "-O", "binary", args.elf, module_file], check=True)
        module = module_file.read_bytes()
    if not module or ap.count(module) != 1:
        raise SystemExit("ELF does not match the module in the OTA AP")
    symbols = set(subprocess.check_output(
        [args.llvm_bin / "llvm-nm", "--defined-only", "-j", args.elf], text=True
    ).splitlines())
    errors = [f"application still linked: {name} ({entry})" for name, entry in REMOVED.items() if entry in symbols]
    errors += [f"retired support still linked: {s}" for s in sorted(REMOVED_SUPPORT & symbols)]
    errors += [f"missing required entry: {s}" for s in sorted(REQUIRED - symbols)]
    for label in ["CheaterIO", "我的应用", "WorkPal"]:
        if label.encode() + b"\0" not in module:
            errors.append(f"missing menu label: {label}")
    for old_brand in [b"Cheater IO\0", b"Turbo IO\0", b"TurboIO\0"]:
        if old_brand in module:
            errors.append(f"old menu brand: {old_brand[:-1].decode()}")
    if errors:
        raise SystemExit("\n".join(errors))
    print(f"Verified CheaterIO, App Gallery, WorkPal and {len(REMOVED)} removed application entries in the packaged module")


if __name__ == "__main__":
    main()
