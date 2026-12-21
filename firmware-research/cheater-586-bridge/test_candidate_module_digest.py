"""Check that the ececwxwv audit verifies module bytes as well as metadata."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import tempfile
import unittest

import audit_ececwxwv as review


class ModuleDigestTests(unittest.TestCase):
    def setUp(self):
        if not hasattr(self, "input"):
            self.skipTest("provide the review directory and --llvm-bin")
        stage = tempfile.TemporaryDirectory(prefix="r3-module-digest-")
        self.addCleanup(stage.cleanup)
        self.work = Path(stage.name) / "review"
        shutil.copytree(self.input, self.work)
        original_pins = review.PINS
        self.addCleanup(setattr, review, "PINS", original_pins)
        review.PINS = dict(original_pins)

    def rewrite(self, name, mutate):
        path = self.work / name
        value = json.loads(path.read_text())
        mutate(value)
        path.write_text(json.dumps(value, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
        # Re-pin the disposable fixture so the semantic check, rather than the
        # outer file identity check, must reject inconsistent metadata.
        review.PINS[name] = hashlib.sha256(path.read_bytes()).hexdigest()

    def test_reviewed_candidate_passes(self):
        self.assertTrue(review.audit(self.work, self.llvm)["verified"])

    def test_old_layout_digest_is_rejected(self):
        self.rewrite("build-inputs.json",
                     lambda spec: spec["moduleLayout"].update(
                         sha256="06f153990494a821191d716c43c1a30efc4c22b43a8b87575d59ff12e4ff2b9b"))
        with self.assertRaisesRegex(ValueError, "module digest mismatch"):
            review.audit(self.work, self.llvm)

    def test_agreeing_wrong_digests_are_rejected_against_ap_bytes(self):
        def change(spec):
            spec["moduleLayout"]["sha256"] = "0" * 64
            spec["moduleSHA256"] = "0" * 64
        self.rewrite("build-inputs.json", change)
        self.rewrite("verification.json", lambda receipt: receipt.update(moduleSHA256="0" * 64))
        with self.assertRaisesRegex(ValueError, "module digest mismatch"):
            review.audit(self.work, self.llvm)

    def test_wrong_receipt_digest_is_rejected(self):
        self.rewrite("verification.json", lambda receipt: receipt.update(moduleSHA256="0" * 64))
        with self.assertRaisesRegex(ValueError, "module digest mismatch"):
            review.audit(self.work, self.llvm)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--llvm-bin", required=True, type=Path)
    args = parser.parse_args()
    ModuleDigestTests.input = args.directory.resolve()
    ModuleDigestTests.llvm = args.llvm_bin.resolve()
    unittest.main(argv=["test_candidate_module_digest"], verbosity=2)
