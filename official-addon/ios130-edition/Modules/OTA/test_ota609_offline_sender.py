import hashlib
import json
import os
import unittest
import zipfile
from dataclasses import replace
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

import ota609_transfer_plan as planner
from ota609_offline_sender import Offline609Sender
from ota609_simulated_device import Simulated609Device


class TransferTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.path = Path(temporary.name) / "fixture.zip"
        self.payloads = {f"file-{index}.bin": bytes([index]) * size
                         for index, size in enumerate([51201, 51200] + [1] * 21)}
        self.manifest = [{"Name": name, "Size": len(blob), "Md5": hashlib.md5(blob).hexdigest(),
                          "BurnMode": 1, "BurnAddr": "0", "BurnPath": ""}
                         for name, blob in self.payloads.items()]
        self.plan = self.build(self.manifest)
        self.now = 0
        self.device_id = "test-device-123456"
        self.device = Simulated609Device(self.plan, self.device_id)
        self.sender = Offline609Sender(self.plan, self.device_id, timeout=5, clock=lambda: self.now)

    def build(self, manifest, payloads=None):
        with zipfile.ZipFile(self.path, "w") as archive:
            archive.writestr(planner.MANIFEST, json.dumps(manifest))
            for name, blob in (self.payloads if payloads is None else payloads).items():
                archive.writestr(name, blob)
        raw = self.path.read_bytes()
        with patch.multiple(planner, R3_BYTES=len(raw), R3_SHA256=hashlib.sha256(raw).hexdigest()):
            return planner.build_plan(self.path)

    def submit(self):
        submission = self.sender.send_next()
        self.assertIsNotNone(submission)
        self.assertTrue(self.sender.host_submitted(submission.correlation, True))
        return submission

    def acknowledge(self, submission):
        receipt = self.device.receive(submission)
        self.assertTrue(receipt.accepted)
        self.assertTrue(self.sender.receive_receipt(receipt.correlation, receipt.accepted))

    def test_manifest_and_slice_coverage(self):
        self.assertEqual(self.plan[2].json, self.manifest)
        self.assertEqual([frame.frame_type for frame in self.plan[:4]], [4, 5, 6, 7])
        reconstructed = {}
        for frame in self.plan[3:]:
            chunk = reconstructed.setdefault(frame.json["Name"], bytearray())
            self.assertEqual(frame.json["Start"], len(chunk))
            self.assertEqual(frame.json["Size"], len(frame.binary))
            self.assertLessEqual(len(frame.binary), 51200)
            chunk.extend(frame.binary)
        self.assertEqual(reconstructed, self.payloads)
        self.assertEqual([len(f.binary) for f in self.plan[3:6]], [51200, 1, 51200])
        with self.assertRaisesRegex(ValueError, "digest mismatch"):
            planner.build_plan(self.path)

    def test_invalid_manifest_rejected(self):
        first = self.manifest[0]
        for row in (self.manifest[1], dict(first, Name="../outside"), dict(first, Size=0),
                    dict(first, Size=51201.0), dict(first, Md5="0" * 32)):
            with self.subTest(row=row), self.assertRaises(ValueError):
                self.build([row] + self.manifest[1:])
        with self.assertRaises(ValueError):
            self.build(self.manifest, dict(self.payloads, extra=b"x"))

    def test_noninteger_start_mode_rejected(self):
        frames = [replace(self.plan[0], json={"Mode": 2.0}), *self.plan[1:]]
        with self.assertRaisesRegex(ValueError, "invalid control frame payload"):
            planner.validate_plan(frames)

    def test_gap_overlap_reorder_and_bad_bytes_rejected(self):
        frame = self.plan[4]
        for start in (51199, 51201):
            bad = replace(frame, json=dict(frame.json, Start=start))
            with self.assertRaises(ValueError):
                planner.validate_plan(self.plan[:4] + [bad] + self.plan[5:])
        for slices in (self.plan[4:], [self.plan[4], self.plan[3], *self.plan[5:]],
                       [*self.plan[3:], frame], [self.plan[3], replace(frame, binary=b"x"), *self.plan[5:]]):
            with self.assertRaises(ValueError):
                planner.validate_plan(self.plan[:3] + slices)

    def test_complete_simulated_transfer_and_reboot_readback(self):
        states = ("started", "versioned", "manifested", "sending")
        with self.assertRaises(RuntimeError):
            self.device.install(True)
        for index in range(len(self.plan)):
            self.acknowledge(self.submit())
            if index < len(states):
                self.assertEqual(self.sender.result["state"], states[index])
        self.assertTrue(self.sender.result["transferSent"])
        self.assertFalse(self.sender.result["authorizedForInstall"])
        self.assertNotIn("deviceId", self.sender.result)
        self.assertFalse(self.device.install(False))
        with self.assertRaises(RuntimeError):
            self.device.reboot()
        self.assertTrue(self.device.install(True))
        self.device.reboot()
        self.assertFalse(self.device.reconnect("wrong version")["matchesTarget"])
        self.device.reboot()
        self.assertTrue(self.device.reconnect(planner.OTA_VERSION)["matchesTarget"])

    def test_simulated_device_binds_only_to_accepted_start(self):
        submission = self.submit()
        rejected = replace(submission, correlation=replace(
            submission.correlation, session_id="unrelated", business=8))
        self.assertFalse(self.device.receive(rejected).accepted)
        self.acknowledge(submission)

    def test_host_and_uncorrelated_receipts_do_not_advance(self):
        submission = self.sender.send_next()
        ticket = submission.correlation
        self.assertFalse(self.sender.receive_receipt(ticket, True))
        self.assertTrue(self.sender.host_submitted(ticket, True))
        self.assertFalse(self.sender.host_submitted(ticket, True))
        for wrong in (replace(ticket, session_id="old"), replace(ticket, device_id="other"),
                      replace(ticket, frame_index=1), replace(ticket, attempt=2),
                      replace(ticket, business=8), replace(ticket, frame_type=5),
                      replace(ticket, frame_index=False), replace(ticket, attempt=1.0)):
            self.assertFalse(self.sender.receive_receipt(wrong, True))
        self.assertIsNone(self.sender.send_next())
        self.assertEqual(self.sender.result["nextIndex"], 0)
        self.acknowledge(submission)

    def test_duplicate_slice_and_expired_attempt(self):
        for _ in range(4):
            old = self.submit()
            self.acknowledge(old)
        pending = self.submit()
        self.assertFalse(self.sender.receive_receipt(old.correlation, True))
        held = self.device.receive(pending)
        self.now = 5
        self.assertFalse(self.sender.receive_receipt(held.correlation, True))
        retry = self.submit()
        self.assertEqual(retry.correlation.frame_index, pending.correlation.frame_index)
        self.assertEqual(retry.correlation.attempt, 2)
        self.assertFalse(self.sender.receive_receipt(held.correlation, True))
        self.acknowledge(retry)
        self.assertEqual(self.sender.result["nextIndex"], 5)

    def test_rejection_at_each_control_frame_exhausts_budget(self):
        for index in range(3):
            with self.subTest(index=index):
                self.setUp()
                for _ in range(index):
                    self.acknowledge(self.submit())
                for attempt in range(1, 4):
                    submission = self.submit()
                    changed = replace(submission, frame=replace(submission.frame, json={}))
                    receipt = self.device.receive(changed)
                    self.assertEqual(receipt.correlation.attempt, attempt)
                    self.assertFalse(receipt.accepted)
                    self.assertTrue(self.sender.receive_receipt(receipt.correlation, receipt.accepted))
                self.assertEqual(self.sender.result["failure"], "DEVICE_REJECTED")
                self.assertIsNone(self.sender.send_next())

    def test_timeout_exhausts_budget(self):
        for attempt in range(1, 4):
            self.assertEqual(self.submit().correlation.attempt, attempt)
            self.now += 5
            self.sender.poll_timeout()
        self.assertEqual(self.sender.result["failure"], "TIMEOUT")
        self.assertIsNone(self.sender.send_next())

    def test_disconnect_cancel_device_change_and_host_failure_are_terminal(self):
        for failure, action in (
            ("DISCONNECTED", lambda ticket: self.sender.disconnect()),
            ("CANCELLED", lambda ticket: self.sender.cancel()),
            ("DEVICE_CHANGED", lambda ticket: self.sender.observe_device("other")),
            ("HOST_SUBMISSION_FAILED", lambda ticket: self.sender.host_submitted(ticket, False)),
        ):
            with self.subTest(failure=failure):
                self.setUp()
                for _ in range(3):
                    self.acknowledge(self.submit())
                pending = self.sender.send_next()
                if failure == "DISCONNECTED":
                    self.device.connected = False
                    with self.assertRaises(ConnectionError):
                        self.device.receive(pending)
                action(pending.correlation)
                self.assertEqual(self.sender.result["failure"], failure)
                self.assertFalse(self.sender.host_submitted(pending.correlation, True))
                self.assertFalse(self.sender.receive_receipt(pending.correlation, True))
                self.assertIsNone(self.sender.send_next())

    @unittest.skipUnless(os.environ.get("OTA609_R3_ZIP"), "set OTA609_R3_ZIP to the pinned R3 archive")
    def test_pinned_r3_archive(self):
        archive = os.environ["OTA609_R3_ZIP"]
        frames = planner.build_plan(archive)
        payloads = planner.load_archive(archive)
        with zipfile.ZipFile(archive) as source:
            self.assertEqual(frames[2].json, json.loads(source.read(planner.MANIFEST)))
        reconstructed = {name: bytearray() for name in payloads}
        for frame in frames[3:]:
            reconstructed[frame.json["Name"]].extend(frame.binary)
        self.assertEqual(reconstructed, payloads)
