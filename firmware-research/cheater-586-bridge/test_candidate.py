"""Negative checks against disposable copies of the reviewed R3 lab candidate."""
import argparse
import io
import json
from pathlib import Path
import shutil
import tempfile
import unittest
import warnings
import zipfile

from audit_candidate import NAME, archive, audit, require


class CandidateTests(unittest.TestCase):
    def setUp(self):
        if not hasattr(self, "input"):
            self.skipTest("run test_candidate.py with the review directory and --llvm-bin")
        stage = tempfile.TemporaryDirectory(prefix="r3-negative-")
        self.addCleanup(stage.cleanup)
        self.work = Path(stage.name) / "test"
        shutil.copytree(self.input, self.work)
        self.zip = self.work / NAME

    def test_unchanged_archive(self):
        result = audit(self.work, self.llvm)
        self.assertEqual(result, json.loads((self.work / "independent-verification.json").read_text()))
        self.assertFalse(result["deviceIO"] or result["authorizedForInstall"])

    def test_zip_tamper(self):
        data = bytearray(self.zip.read_bytes())
        data[len(data)//2] ^= 1
        self.zip.write_bytes(data)
        with self.assertRaisesRegex(ValueError, "identity mismatch"):
            audit(self.work, self.llvm)

    def test_wrong_build_manifest(self):
        p = self.work / "build-inputs.json"
        data = json.loads(p.read_text())
        data["release"] = "CROWN2-R2"
        p.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, "identity mismatch"):
            audit(self.work, self.llvm)

    def test_wrong_receipt(self):
        (self.work / "verification.json").write_text('{"passed":true}')
        with self.assertRaisesRegex(ValueError, "identity mismatch"):
            audit(self.work, self.llvm)

    def test_truncated_zip(self):
        with self.assertRaises(zipfile.BadZipFile):
            archive(self.zip.read_bytes()[:-32])

    def test_extra_member(self):
        with zipfile.ZipFile(self.zip, "a") as candidate:
            candidate.writestr("extra", b"extra")
        with self.assertRaisesRegex(ValueError, "inventory"):
            archive(self.zip.read_bytes())

    def test_duplicate_member(self):
        with warnings.catch_warnings(), zipfile.ZipFile(self.zip, "a") as candidate:
            warnings.simplefilter("ignore", UserWarning)
            candidate.writestr("OtaFileInfo.json", b"[]")
        with self.assertRaisesRegex(ValueError, "inventory"):
            archive(self.zip.read_bytes())

    def test_modified_payload(self):
        files, _ = archive(self.zip.read_bytes())
        files["nuttx_ap.bin"] = files["nuttx_ap.bin"][:-1]
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, "w") as candidate:
            for name, data in files.items():
                candidate.writestr(name, data)
        with self.assertRaisesRegex(ValueError, "payload integrity"):
            archive(buf.getvalue())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--llvm-bin", required=True, type=Path)
    args = parser.parse_args()
    CandidateTests.input = args.directory.resolve()
    CandidateTests.llvm = args.llvm_bin.resolve()
    require((CandidateTests.input / NAME).is_file(), "missing candidate")
    unittest.main(argv=["test_candidate"], verbosity=2)
