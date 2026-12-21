"""Publish one macOS build as a unit. Caller owns the variant build lock."""
import ctypes
import os
from pathlib import Path
import stat
import sys


def exchange(left, right):
    # Darwin renamex_np(RENAME_SWAP) exchanges two directories atomically.
    swap = ctypes.CDLL(None, use_errno=True).renamex_np
    swap.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    swap.restype = ctypes.c_int
    if swap(os.fsencode(left), os.fsencode(right), 2):
        code = ctypes.get_errno()
        raise OSError(code, os.strerror(code))


def publish(work, output, variant):
    if variant not in ("standard", "ota586") or work.resolve().parent != output.resolve():
        raise ValueError("Unexpected build directory or variant")
    names = ["TurboAssistant-Swift.h", "TurboIOPrivateAddon.dylib"]
    if variant == "standard":
        names.append("libTurboAssistant.dylib")
    current = output / (".current-" + variant)
    batch = work / "publish"
    batch.mkdir()
    for name in names:
        if not stat.S_ISREG((work / name).lstat().st_mode):
            raise ValueError("Invalid build artifact: " + name)
        os.link(work / name, batch / name)
    if current.is_symlink():
        raise ValueError("Unexpected active directory link")
    current.mkdir(exist_ok=True)
    if not set(os.listdir(current)) <= set(names):
        raise ValueError("Unexpected files in active build directory")
    # On migration, pin the old files before swapping their public names to
    # stable aliases. A failed migration still resolves to the original bytes.
    missing = []
    for name in names:
        public, old = output / name, current / name
        alias = str(Path(current.name) / name)
        if old.is_symlink() or (old.exists() and not old.is_file()):
            raise ValueError("Invalid previous artifact: " + name)
        if public.is_symlink():
            if os.readlink(public) != alias:
                raise ValueError("Unexpected output link: " + name)
            continue
        if public.exists():
            if not public.is_file():
                raise ValueError("Invalid public artifact: " + name)
            if not old.exists():
                os.link(public, old)
            elif not public.samefile(old):
                raise ValueError("Conflicting public artifact: " + name)
        temp = work / (name + ".link")
        temp.symlink_to(alias)
        if public.exists():
            os.replace(temp, public)
        else:
            missing.append((temp, public))
    exchange(batch, current)
    # A new name must never point into an empty or incomplete old batch.
    for temp, public in missing:
        os.replace(temp, public)


if __name__ == "__main__":
    publish(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3])
