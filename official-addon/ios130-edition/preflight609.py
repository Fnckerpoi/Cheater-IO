"""Read-only T10822 host checks. Never start an app or an OTA session."""
import argparse
import asyncio
import hashlib
import json
import io
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from datetime import datetime
from pathlib import Path

from verify_input import verify

FIRMWARE = Path(__file__).resolve().parents[2] / "firmware-research/strix-1.0.8.22"
TARGET = "1.0.8.22"
LABEL = "Strix OS " + TARGET
VERSION = "01.00.08.0022"
AP = "nuttx_ap.bin"
METADATA = {"smf.json"}
PACKAGES = {
    "candidate/T10822-CROWN-R3-lab.zip":
        "33f7d1a94fa42e62c779cdd28a72564090d1a62f7b4e694d7b64bc1941b43bd1",
}
STOCK_HASHES = {
    "329f84036737fbb76c21f9837bb9c01fc550f7ad185039ce97271fc02a1468d5",
    "20495a637133ef25d838ba2f5cd8e19fc8fb78150a6ffc3f184fe6ff0ef5aac0",
}


def inspect_host(ipa):
    # Use the same private copy for identity, capability and signature checks.
    with tempfile.TemporaryDirectory(prefix="host609-") as work:
        snapshot = Path(work, "input.ipa")
        shutil.copyfile(ipa, snapshot)
        audit = verify(snapshot, versions=("1.1.5",))
        if (audit["version"], audit["build"], audit.get("readOnly")) != ("1.1.5", "609", True):
            raise ValueError("expected read-only 1.1.5 (609) audit")
        app = Path(work, "Payload/Runner.app")
        subprocess.run(["/usr/bin/ditto", "-x", "-k", snapshot, work], check=True, timeout=120)
        probe = Path(work, "inspect609")
        source = Path(__file__).resolve().parent / "Integration/Host609.swift"
        subprocess.run(["/usr/bin/xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library", source,
                        "-o", probe], check=True, timeout=120)
        host = json.loads(subprocess.check_output([probe, app], timeout=10))
        signed = subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "--deep", app],
                                capture_output=True, timeout=60)
        host["signature"] = "verified" if signed.returncode == 0 else (
            "invalid" if b"invalid signature" in signed.stderr else "verification_failed")
        if host["projectBundleID"] != audit["projectBundleID"] or host["bundleID"] != audit["bundleID"]:
            raise ValueError("609 bundle identity mismatch")
        host["archiveSHA256"] = audit["archive"]["sha256"]
        return host, audit


def _payloads(data):
    # smf.json is package metadata, not an OTA payload; every other file is hashed.
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        return {
            info.filename: {"size": info.file_size,
                            "sha256": hashlib.sha256(archive.read(info)).hexdigest()}
            for info in archive.infolist()
            if not info.is_dir() and info.filename not in METADATA
        }


def _read_with_retry(path, attempts=6):
    import time
    for attempt in range(attempts):
        try:
            return path.read_bytes()
        except FileNotFoundError:
            if attempt == attempts - 1:
                raise
            time.sleep(0.25)
def check_firmware(directory, card=None):
    candidate = directory / "candidate/T10822-CROWN-R3-lab.zip"
    lab_data = _read_with_retry(candidate)
    if hashlib.sha256(lab_data).hexdigest() != PACKAGES["candidate/T10822-CROWN-R3-lab.zip"]:
        raise ValueError("T10822 digest mismatch: candidate archive")
    stock_path = directory / "stock/Strix-OS-public-ip-xodkhtig-reconstructed.zip"
    if not stock_path.exists():
        stock_path = next((x for x in sorted((directory / "stock").glob("*.zip"))
                           if hashlib.sha256(_read_with_retry(x)).hexdigest() in STOCK_HASHES), None)
    if stock_path is None:
        raise ValueError("T10822 stock archive not found")
    original = _payloads(_read_with_retry(stock_path))
    lab = _payloads(lab_data)
    changed = {key for key in original if original[key] != lab[key]}
    if (len(original) != 23 or original.keys() != lab.keys() or changed != {AP}):
        raise ValueError("unexpected T10822 payload changes")
    return {"firmware": TARGET, "payloadsPerArchive": len(original),
            "changedPayloads": [AP], "stockCard": "card_supplied" if card is not None else "not_supplied"}


def phone_status(info, apps, audit):
    app = apps.get(audit["projectBundleID"], {})
    os_version = info.get("ProductVersion") or ""
    minimum = tuple(map(int, audit["minimumOSVersion"].split(".")))
    version_ok = bool(re.fullmatch(r"[0-9]+(?:[.][0-9]+){1,2}", os_version)) and (
        tuple(map(int, os_version.split("."))) >= minimum)
    return {
        "product": info.get("ProductType"), "iOS": os_version,
        "meetsMinimumRequirements": version_ok and info.get("DeviceClass") == "iPhone" and
        info.get("CPUArchitecture") in ("arm64", "arm64e") and 1 in info.get("SupportedDeviceFamilies", []),
        "projectBundleID": audit["projectBundleID"],
        "installedVersion": app.get("CFBundleShortVersionString"), "installedBuild": app.get("CFBundleVersion"),
        "installed609MetadataMatches": bool(app) and app.get("CFBundleIdentifier") == audit["projectBundleID"] and
        app.get("CFBundleExecutable") == "Runner" and app.get("CFBundleShortVersionString") == audit["version"]
        and app.get("CFBundleVersion") == audit["build"],
    }


# Keep the device response separate from the server check and never expose raw log text.
PREFIX = re.compile(r"^\[INFO\]\[([0-9-]+ [0-9:.]+)\]\[pid=([0-9]+)\] \| \[OTA\] (.*)$")
REPLY = "[GlassesOTAService] _handleGlassesEvent type=OTA_TRANSFER_MSG_GET_GLASS_OS_VERSION "
REQUEST = "[FotaService] "
CHECK = "[OtaFlow] phase=check "


def observations(lines):
    events = []
    for line in lines:
        match = PREFIX.fullmatch(line)
        if not match or not match[3].startswith((REPLY, REQUEST, CHECK)):
            continue
        try:
            at = datetime.fromisoformat(match[1])
        except ValueError:
            continue
        events.append((at, match[2], match[3]))
    events.sort(key=lambda event: event[0])
    replies = [e for e in events if e[2].startswith(REPLY)]
    if not replies:
        return {"state": "no_version_reply"}
    def precedes_request(reply):
        at, pid, _ = reply
        return any(owner == pid and msg.startswith(REQUEST) and "glassesOsVersion=" in msg
                   and 0 <= (at - t).total_seconds() <= 15 for t, owner, msg in events)
    valid = [e for e in replies if precedes_request(e)]
    if not valid:
        return {"state": "no_version_reply"}
    at, pid, text = valid[-1]
    result = {"at": at.isoformat(), "state": "unconfirmed", "serverCheck": "unknown"}
    if sum(t == at for t, _, _ in replies) != 1:
        return result
    expected = (re.escape(REPLY + "json={OsVersion: " + LABEL) + r", OtaValidationStateCode: ([0-9]+), "
                r"OtaValidationState: idle, OtaValidationConfirmed: true, "
                + re.escape("PackageInfoVersions: [1, 2], PackageTypes: [files, zip]}"))
    response = re.fullmatch(expected, text)
    if not response:
        return result
    result.update(osLabel=LABEL, idle=True, confirmed=True, rawStateCode=response[1])
    related = [(t, msg) for t, owner, msg in events if owner == pid and abs((t - at).total_seconds()) <= 15]
    requests = [(t, msg) for t, msg in related if msg.startswith(REQUEST) and "glassesOsVersion=" in msg]
    if len(requests) != 1:
        return result
    start, request = requests[0]
    app_version = "01.01.05.0609"
    fields = (f"deviceType=iOS, appType=RayNeoAI, appVersion={app_version}, glassesType=RayNeoS3, "
              f"glassesOsVersion={TARGET}, packageName=strix, versionCode={VERSION}, packageType=firmware,")
    if (not request.endswith(fields) or any(request.count(key) != 1 for key in
            ("deviceType=", "appVersion=", "glassesType=", "glassesOsVersion=", "versionCode="))):
        return result
    result.update(state="observed_base_match", glassesType="S3", versionCode=VERSION)
    checks = [m for t, m in related if t >= start and m.startswith(CHECK)]
    parsed = [re.fullmatch(re.escape(CHECK) + r"checkSucceeded=(true|false) hasUpdate=(true|false) reason=([A-Za-z0-9_]+)", m) for m in checks]
    if checks and all(item and item.group(1) == "false" and item.group(3) == "api_failed" for item in parsed):
        result["serverCheck"] = "api_failed"
    elif len(checks) == 1 and parsed[0] is not None and parsed[0].group(1) == "true":
        result["serverCheck"] = "succeeded"
    return result


def imported_observation(path):
    with path.open("rb") as stream:
        raw = stream.read(5_000_001)
    if len(raw) > 5_000_000:
        raise ValueError("609 log exceeds 5 MB")
    return observations(raw.decode("utf-8-sig").splitlines())


async def read_phone(udid, audit):
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.house_arrest import HouseArrestService
    from pymobiledevice3.services.installation_proxy import InstallationProxyService

    async with await create_using_usbmux(serial=udid, autopair=False) as lock:
        async with InstallationProxyService(lock) as service:
            bundle = audit["projectBundleID"]
            apps = await service.get_apps(application_type="User", bundle_identifiers=[bundle])
        result = phone_status(lock.all_values, apps, audit)
        if not result["installed609MetadataMatches"]:
            return result
        result["logHostBuild"] = audit["build"]
        base = "Library/Application Support/"
        root = base + "appLog/"
        try:
            async with await HouseArrestService.create(lock, bundle) as files:
                days = sorted(n for n in await files.listdir(root) if re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", n))
                logs = []
                for day in days[-2:]:
                    for name in await files.listdir(root + day):
                        if name.endswith(".log") and "/" not in name:
                            path = root + day + "/" + name
                            meta = await files.stat(path)
                            logs.append((meta["st_mtime"], meta["st_size"], path))
                lines = []
                for _, size, path in sorted(logs, reverse=True)[:3]:
                    if size > 5_000_000:
                        result["observation"] = {"state": "log_too_large"}
                        return result
                    raw = await files.get_file_contents(path)
                    if len(raw) != size:
                        result["observation"] = {"state": "changed_during_read"}
                        return result
                    lines.extend(raw.decode("utf8", "replace").splitlines())
                result["observation"] = observations(lines)
        except Exception as error:
            # Store access is optional on iOS. Do not expose paths or device identifiers.
            result["logAccessError"] = type(error).__name__
        return result


def recovery_replay(events):
    """Evaluate one normalized offline trace. A matching trace cannot prove physical rollback."""
    order = ("baseline", "disconnected", "clientReady", "readback", "cards")
    if not isinstance(events, list) or len(events) != len(order):
        return "incomplete"
    previous = -1
    for kind, row in zip(order, events):
        if not isinstance(row, dict) or row.get("event") != kind:
            return "unexpected_sequence"
        ms = row.get("ms")
        if type(ms) is not int or ms <= previous:
            return "invalid_time"
        previous = ms
        alias = row.get("device")
        if (not isinstance(alias, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", alias)
                or alias.lower() in ("unknown", "masked", "null", "none") or alias != events[0]["device"]):
            return "device_unconfirmed"
        fields = {"event", "device", "ms"}
        if kind in ("baseline", "readback"):
            fields.update(("OsVersion", "versionCode", "OtaValidationState", "OtaValidationConfirmed", "Result"))
            if (row.get("OsVersion") != LABEL or row.get("versionCode") != VERSION
                    or row.get("OtaValidationState") != "idle" or row.get("OtaValidationConfirmed") is not True
                    or row.get("Result") is not True):
                return "invalid_readback"
        if kind == "baseline":
            fields.update(("BatteryLevel", "automaticUpdatesOff", "PackageTypes"))
            level = row.get("BatteryLevel")
            if (type(level) is not int or not 50 <= level <= 100 or row.get("automaticUpdatesOff") is not True
                    or not isinstance(row.get("PackageTypes"), list) or "files" not in row["PackageTypes"]):
                return "preflight_incomplete"
        if kind == "readback":
            fields.add("queryMs")
            query = row.get("queryMs")
            if type(query) is not int or query - events[2]["ms"] < 60_000:
                return "cooldown"
            if not 0 < ms - query <= 60_000:
                return "stale_readback"
        if kind == "cards":
            fields.update(("queryMs", "hostAccepted", "dualCardReply"))
            query = row.get("queryMs")
            if (type(query) is not int or query <= events[3]["ms"] or not 0 < ms - query <= 6000
                    or row.get("hostAccepted") is not True or row.get("dualCardReply") is not True):
                return "cards_unconfirmed"
        if set(row) != fields:
            return "unexpected_fields"
    return "offline_sequence_matches"


def read_json(path):
    def unique(items):
        row = dict(items)
        if len(row) != len(items):
            raise ValueError("duplicate JSON key")
        return row

    data = json.loads(path.read_bytes(), object_pairs_hook=unique)
    if data is None:
        raise ValueError("expected a JSON object or array")
    return data


def current_observation(phone, now):
    observation = phone.get("observation", {})
    if (not phone["meetsMinimumRequirements"] or not phone["installed609MetadataMatches"]
            or phone.get("logHostBuild") != "609" or observation.get("state") != "observed_base_match"
            or observation.get("serverCheck") != "succeeded"):
        return False
    return 0 <= (now - datetime.fromisoformat(observation["at"])).total_seconds() <= 15


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path, nargs="?", default=Path.home() / "Downloads/雷鸟 AI 眼镜_1.1.5.ipa")
    parser.add_argument("--host-only", action="store_true", help="check 609 without T10822 archives")
    parser.add_argument("--firmware", type=Path, default=FIRMWARE)
    parser.add_argument("--card", type=Path, help="compare supplied update metadata to stock only")
    parser.add_argument("--replay", type=Path, help="normalized offline recovery events")
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--usb", metavar="UDID", help="read from an already paired iPhone")
    source.add_argument("--log", type=Path, help="inspect one exported 609 log offline")
    args = parser.parse_args()
    if args.host_only and (args.card or args.replay):
        parser.error("--card and --replay require the T10822 checks")
    try:
        host, audit = inspect_host(args.ipa)
        report = {"ipa": audit["version"], "build": audit["build"], "host": host,
                  "runtimeValidated": False, "recoveryVerified": False, "authorizedForInstall": False}
        if not args.host_only:
            report.update(check_firmware(args.firmware, read_json(args.card) if args.card else None))
        if args.log:
            report["offlineObservation"] = imported_observation(args.log)
        if args.replay:
            report["offlineReplay"] = recovery_replay(read_json(args.replay))
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.error(str(error))
    if args.usb:
        try:
            phone = asyncio.run(asyncio.wait_for(read_phone(args.usb, audit), 30))
        except Exception as error:
            parser.error(f"USB read failed ({type(error).__name__})")
        report["phone"] = phone
        report["current609Observation"] = current_observation(phone, datetime.now())
    print(json.dumps(report, indent=2))
    if args.log and report["offlineObservation"]["state"] != "observed_base_match":
        return 2
    if args.replay and report["offlineReplay"] != "offline_sequence_matches":
        return 2
    if args.usb and not report["current609Observation"]:
        return 2
    return 0 if host["signature"] == "verified" else 3


if __name__ == "__main__":
    sys.exit(main())
