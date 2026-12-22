"""Synthetic replay only. No live device, account, or installation required."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta

import preflight609 as pre
from verify_input import load_audit

AUDIT = load_audit("1.1.5")
HERE = Path(__file__).resolve().parent


def trace():
    device = {"device": "fixture-A"}
    status = dict(device, OsVersion=pre.LABEL, versionCode=pre.VERSION, OtaValidationState="idle",
                  OtaValidationConfirmed=True, Result=True)
    return [dict(status, event="baseline", ms=0, BatteryLevel=50, automaticUpdatesOff=True, PackageTypes=["files"]),
            dict(device, event="disconnected", ms=100),
            dict(device, event="clientReady", ms=400),
            dict(status, event="readback", queryMs=60400, ms=61000),
            dict(device, event="cards", queryMs=61100, ms=67100, hostAccepted=True, dualCardReply=True)]


class Recovery(unittest.TestCase):
    def test_sequence(self):
        events = trace()
        self.assertEqual(pre.recovery_replay(events), "offline_sequence_matches")
        self.assertEqual(pre.recovery_replay(events[:-1]), "incomplete")
        events[1], events[2] = events[2], events[1]
        self.assertEqual(pre.recovery_replay(events), "unexpected_sequence")

    def test_faults(self):
        for index, field, value, reason in [
            (0, "BatteryLevel", 49, "preflight_incomplete"),
            (0, "BatteryLevel", 101, "preflight_incomplete"),
            (0, "automaticUpdatesOff", 1, "preflight_incomplete"),
            (0, "PackageTypes", ["zip"], "preflight_incomplete"),
            (1, "device", "*", "device_unconfirmed"),
            (2, "device", "fixture-B", "device_unconfirmed"),
            (2, "ms", 100, "invalid_time"),
            (3, "queryMs", 60399, "cooldown"),
            (3, "ms", 120401, "stale_readback"),
            (3, "OsVersion", "Strix OS 1.0.8.13", "invalid_readback"),
            (3, "versionCode", "01.00.08.0013", "invalid_readback"),
            (3, "OtaValidationConfirmed", 1, "invalid_readback"),
            (3, "OtaValidationState", "updating", "invalid_readback"),
            (3, "Result", False, "invalid_readback"),
            (4, "hostAccepted", False, "cards_unconfirmed"),
            (4, "dualCardReply", False, "cards_unconfirmed"),
            (4, "queryMs", 61000, "cards_unconfirmed"),
            (4, "ms", 67101, "cards_unconfirmed"),
        ]:
            with self.subTest(index=index, field=field, value=value):
                events = trace()
                events[index][field] = value
                self.assertEqual(pre.recovery_replay(events), reason)

    def test_malformed_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp, "trace.json")
            for data in ('[{"device":"A","device":"B"}]', "null"):
                path.write_text(data)
                with self.assertRaises(ValueError):
                    pre.read_json(path)


class Observations(unittest.TestCase):
    def setUp(self):
        self.at = datetime(2026, 12, 22, 10, 25, 8)
        self.lines = [
            "[INFO][2026-12-22 10:25:08.000][pid=10] | [OTA] [FotaService] request: "
            "deviceType=iOS, appType=RayNeoAI, appVersion=01.01.05.0609, glassesType=RayNeoS3, "
            "glassesOsVersion=1.0.8.22, packageName=strix, versionCode=01.00.08.0022, packageType=firmware,",
            "[INFO][2026-12-22 10:25:08.010][pid=10] | [OTA] [GlassesOTAService] _handleGlassesEvent "
            "type=OTA_TRANSFER_MSG_GET_GLASS_OS_VERSION json={OsVersion: Strix OS 1.0.8.22, "
            "OtaValidationStateCode: 4294967295, OtaValidationState: idle, OtaValidationConfirmed: true, "
            "PackageInfoVersions: [1, 2], PackageTypes: [files, zip]}",
            "[INFO][2026-12-22 10:25:08.020][pid=10] | [OTA] [OtaFlow] phase=check "
            "checkSucceeded=false hasUpdate=false reason=api_failed",
        ]

    def test_609_server_failure_and_wrong_host(self):
        obs = pre.observations(reversed(self.lines))
        self.assertEqual(obs["state"], "observed_base_match")
        self.assertEqual(obs["serverCheck"], "api_failed")
        self.assertEqual(obs["rawStateCode"], "4294967295")
        wrong = [line.replace("01.01.05.0609", "01.01.01.0586") for line in self.lines]
        self.assertEqual(pre.observations(wrong)["state"], "unconfirmed")

    def test_export_is_offline_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp, "609.log")
            log.write_text(chr(10).join(self.lines + ["sensitive detail"]), encoding="utf-8")
            obs = pre.imported_observation(log)
            self.assertEqual(obs["state"], "observed_base_match")
            self.assertNotIn("sensitive detail", json.dumps(obs))
            self.assertFalse(pre.current_observation({"meetsMinimumRequirements": True,
                                                      "installed609MetadataMatches": False,
                                                      "observation": obs}, self.at))
            log.write_bytes(b"x" * 5_000_001)
            with self.assertRaises(ValueError):
                pre.imported_observation(log)

    def test_unrelated_or_contradictory(self):
        for index, old, new in [(0, "pid=10", "pid=20"), (0, "0022", "0013"),
                                (0, "RayNeoS3", "RayNeoS2"), (0, "packageName=strix,", "packageName=strix OS,"),
                                (1, "files", "other")]:
            lines = self.lines.copy()
            lines[index] = lines[index].replace(old, new)
            self.assertNotEqual(pre.observations(lines)["state"], "observed_base_match")
        bad = self.lines[1].replace("OtaValidationConfirmed: true", "OtaValidationConfirmed: false")
        self.assertNotEqual(pre.observations(self.lines + [bad])["state"], "observed_base_match")

    def test_only_standard_project_identity_matches_609(self):
        target = AUDIT["projectBundleID"]
        self.assertNotEqual(target, AUDIT["bundleID"])
        package = (HERE / "package.mjs").read_text()
        self.assertIn(f"const researchID = '{target}';", package)
        for bundle, version, build, expected in [
            (target, "1.1.5", "609", True),
            (target, "1.1.1", "586", False),
            (target, "1.1.5", "586", False),
            (target + ".ScanLab", "1.1.5", "609", False),
            (AUDIT["bundleID"], "1.1.5", "609", False),
        ]:
            with self.subTest(bundle=bundle, version=version, build=build):
                app = dict(CFBundleIdentifier=bundle, CFBundleExecutable="Runner",
                           CFBundleShortVersionString=version, CFBundleVersion=build)
                for key in (bundle, target):
                    status = pre.phone_status({}, {key: app}, AUDIT)
                    self.assertIs(status["installed609MetadataMatches"], expected)

    def test_hardware_and_freshness(self):
        info = dict(ProductVersion="27.2.1", DeviceClass="iPhone", CPUArchitecture="arm64e", SupportedDeviceFamilies=[1])
        app = dict(CFBundleIdentifier=AUDIT["projectBundleID"], CFBundleExecutable="Runner",
                   CFBundleShortVersionString="1.1.5", CFBundleVersion="609")
        apps = {AUDIT["projectBundleID"]: app}
        self.assertFalse(pre.phone_status(info, {}, AUDIT)["installed609MetadataMatches"])
        for key, value in [("CPUArchitecture", "x86_64"), ("ProductVersion", "15.9"), ("DeviceClass", "iPad")]:
            self.assertFalse(pre.phone_status({**info, key: value}, apps, AUDIT)["meetsMinimumRequirements"])
        phone = pre.phone_status(info, apps, AUDIT)
        lines = self.lines.copy()
        phone.update(logHostBuild="609", observation=pre.observations(lines))
        self.assertFalse(pre.current_observation(phone, self.at))
        lines[2] = lines[2].replace("Succeeded=false", "Succeeded=true").replace("api_failed", "data_null")
        phone["observation"] = pre.observations(lines)
        self.assertTrue(pre.current_observation(phone, self.at + timedelta(seconds=15)))
        self.assertFalse(pre.current_observation(phone, self.at + timedelta(seconds=16)))
        self.assertFalse(pre.current_observation(phone, self.at - timedelta(seconds=1)))
        phone["logHostBuild"] = "586"
        self.assertFalse(pre.current_observation(phone, self.at))


@unittest.skipUnless(os.getenv("IOS609_TEST_IPA"), "set IOS609_TEST_IPA to verify real archives")
class Archives(unittest.TestCase):
    def test_inputs_and_replay(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp, "events.json")
            path.write_text(json.dumps(trace()))
            result = subprocess.run([sys.executable, "-B", str(HERE / "preflight609.py"),
                                     os.environ["IOS609_TEST_IPA"], "--replay", str(path)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 3, result.stderr)
            report = json.loads(result.stdout)
            self.assertEqual(report["host"]["signature"], "invalid")
            self.assertEqual(report["host"]["rayneoNet"], "1.4.11")
            self.assertEqual(report["host"]["archiveSHA256"], AUDIT["archive"]["sha256"])
            self.assertEqual(report["offlineReplay"], "offline_sequence_matches")
            for key in ("runtimeValidated", "recoveryVerified", "authorizedForInstall"):
                self.assertIs(report[key], False)
            log = Path(tmp, "609.log")
            log.write_text("No device response")
            self.assertEqual(pre.imported_observation(log)["state"], "no_version_reply")
            first = Path(tmp, next(iter(pre.PACKAGES)))
            first.parent.mkdir()
            first.write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "digest mismatch"):
                pre.check_firmware(Path(tmp))

    def test_609_without_other_releases_or_firmware(self):
        import shutil
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            edition = root / "official-addon/ios130-edition"
            (edition / "Integration").mkdir(parents=True)
            release = root / "official-apps/ios/1.1.5"
            release.mkdir(parents=True)
            (release / "audit.json").write_text(json.dumps(AUDIT))
            for file in ("preflight609.py", "verify_input.py", "Integration/Host609.swift"):
                shutil.copyfile(HERE / file, edition / file)
            result = subprocess.run([sys.executable, "-B", str(edition / "preflight609.py"),
                                     os.environ["IOS609_TEST_IPA"], "--host-only"], capture_output=True, text=True)
            self.assertEqual(result.returncode, 3, result.stderr)
            report = json.loads(result.stdout)
            self.assertNotIn("firmware", report)
            self.assertEqual(report["host"]["bundleID"], AUDIT["bundleID"])
            self.assertEqual(report["host"]["projectBundleID"], AUDIT["projectBundleID"])
            self.assertTrue(report["host"]["externalAccessory"])
            self.assertTrue(report["host"]["bluetoothCentral"])

    def test_packaging_blocked(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp, "blocked.ipa")
            result = subprocess.run(["node", str(HERE / "package.mjs"), os.environ["IOS609_TEST_IPA"],
                                     "unused.dylib", str(out)], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Read-only host audit", result.stderr)
            self.assertEqual(list(Path(tmp).iterdir()), [])


if __name__ == "__main__":
    unittest.main()
