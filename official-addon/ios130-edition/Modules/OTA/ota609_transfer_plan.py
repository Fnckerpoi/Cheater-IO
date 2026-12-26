"""Offline 609 transfer plan builder.

This module validates a pinned T10822 archive and produces the business-9
frames that a future verified installer would send. It never opens a device
connection and never sends a frame.
"""
from __future__ import annotations

import hashlib
import io
import json
import re
import zipfile
from dataclasses import dataclass
from pathlib import Path

R3_BYTES = 11_539_869
R3_SHA256 = "33f7d1a94fa42e62c779cdd28a72564090d1a62f7b4e694d7b64bc1941b43bd1"
MANIFEST = "OtaFileInfo.json"
MAX_SLICE = 51_200
OTA_VERSION = "Strix OS 1.0.8.22"

@dataclass(frozen=True)
class Frame:
    frame_type: int
    json: dict | list
    binary: bytes = b""

def _varint(value: int) -> bytes:
    if value < 0: raise ValueError("negative varint")
    out = bytearray()
    while True:
        byte = value & 0x7f
        value >>= 7
        out.append(byte | (0x80 if value else 0))
        if not value: return bytes(out)

def encode_frame(frame_type: int, payload=None, binary: bytes = b"") -> bytes:
    if not 1 <= frame_type <= 0xffffffff: raise ValueError("invalid frame type")
    out = bytearray(b"\x08\x01")
    out += b"\x10" + _varint(frame_type)
    if payload:
        raw = json.dumps(payload, separators=(",", ":"), ensure_ascii=False, allow_nan=False).encode()
        out += b"\x1a" + _varint(len(raw)) + raw
    if binary:
        out += b"\x22" + _varint(len(binary)) + binary
    if not 4 <= len(out) <= 65_536: raise ValueError("frame size out of bounds")
    return bytes(out)

def load_archive(path):
    _, data = _load_archive(path)
    return data

def _load_archive(path):
    raw = Path(path).read_bytes()
    if len(raw) != R3_BYTES or hashlib.sha256(raw).hexdigest() != R3_SHA256:
        raise ValueError("T10822 R3 archive digest mismatch")
    return _read_archive(raw)

def _read_archive(raw):
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        names = archive.namelist()
        if len(names) != 24 or len(set(names)) != 24 or any(not valid_name(n) for n in names):
            raise ValueError("unexpected archive members")
        if MANIFEST not in names:
            raise ValueError("missing manifest")
        rows = json.loads(archive.read(MANIFEST))
        if not isinstance(rows, list) or len(rows) != 23:
            raise ValueError("unexpected manifest rows")
        data = {}
        for row in rows:
            name = row.get("Name") if isinstance(row, dict) else None
            if not isinstance(name, str) or name in data or name == MANIFEST or name not in names:
                raise ValueError("invalid manifest member")
            blob = archive.read(name)
            if not valid_row(row) or row["Size"] != len(blob) or row["Md5"] != hashlib.md5(blob).hexdigest():
                raise ValueError("manifest mismatch: " + name)
            data[name] = blob
        if set(data) != set(names) - {MANIFEST}: raise ValueError("manifest coverage mismatch")
        return rows, data

def build_plan(path, chunk_size: int = MAX_SLICE) -> list[Frame]:
    if type(chunk_size) is not int or not 1 <= chunk_size <= MAX_SLICE: raise ValueError("invalid chunk size")
    manifest, data = _load_archive(path)
    frames = [Frame(4, {"Mode": 2}), Frame(5, {"OtaVersion": OTA_VERSION}), Frame(6, manifest)]
    for name, blob in data.items():
        for start in range(0, len(blob), chunk_size):
            part = blob[start:start + chunk_size]
            frames.append(Frame(7, {"Name": name, "Start": start, "Size": len(part)}, part))
    validate_plan(frames)
    return frames

def summarize_plan(frames: list[Frame]) -> dict:
    counts = {}
    binary_bytes = 0
    for frame in frames:
        counts[str(frame.frame_type)] = counts.get(str(frame.frame_type), 0) + 1
        binary_bytes += len(frame.binary)
    return {"frameCounts": counts, "binaryBytes": binary_bytes, "transferSent": False, "authorizedForInstall": False}

def valid_name(name):
    return (isinstance(name, str) and re.fullmatch(r"[A-Za-z0-9_.-]+", name)
            and name not in (".", ".."))

def valid_row(row):
    return (isinstance(row, dict) and valid_name(row.get("Name"))
            and row["Name"] != MANIFEST and type(row.get("Size")) is int
            and row["Size"] > 0 and isinstance(row.get("Md5"), str)
            and re.fullmatch(r"[0-9a-f]{32}", row["Md5"]))

def validate_plan(frames):
    """Verify control frames and reconstruct each member in manifest order."""
    if len(frames) < 4 or [f.frame_type for f in frames[:3]] != [4, 5, 6]:
        raise ValueError("invalid control frame order")
    start = frames[0].json
    if (start != {"Mode": 2} or type(start["Mode"]) is not int
            or frames[1].json != {"OtaVersion": OTA_VERSION}
            or any(f.binary for f in frames[:3])):
        raise ValueError("invalid control frame payload")
    manifest = frames[2].json
    if not isinstance(manifest, list) or len(manifest) != 23 or not all(map(valid_row, manifest)):
        raise ValueError("invalid manifest")
    if len({row["Name"] for row in manifest}) != len(manifest):
        raise ValueError("duplicate manifest member")
    chunks = iter(frames[3:])
    for row in manifest:
        offset = 0
        digest = hashlib.md5()
        while offset < row["Size"]:
            frame = next(chunks, None)
            if frame is None:
                raise ValueError("missing slice")
            size = len(frame.binary)
            if (frame.frame_type != 7 or type(frame.binary) is not bytes
                    or not 0 < size <= min(MAX_SLICE, row["Size"] - offset)
                    or not isinstance(frame.json, dict)
                    or type(frame.json.get("Start")) is not int
                    or type(frame.json.get("Size")) is not int
                    or frame.json != {"Name": row["Name"], "Start": offset, "Size": size}):
                raise ValueError("invalid slice coverage")
            digest.update(frame.binary)
            offset += size
        if digest.hexdigest() != row["Md5"]:
            raise ValueError("slice digest mismatch: " + row["Name"])
    if next(chunks, None) is not None:
        raise ValueError("extra slices")
    for frame in frames:
        encode_frame(frame.frame_type, frame.json, frame.binary)
