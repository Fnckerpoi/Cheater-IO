"""Verify offline layout checks with the pinned manifest and synthetic negative cases."""
import copy
import json
import unittest

from link_check import check_layout, validate_manifest
from verify import REV, R2, run


class LayoutReview(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.raw = run("git", "show", f"{REV}:{R2}/build-inputs.json", capture_output=True).stdout
        cls.manifest = json.loads(cls.raw)

    def setUp(self):
        self.spec = copy.deepcopy(self.manifest)
        self.addresses = {k: int(v, 16) for k, v in self.spec["moduleLayout"]["entrypoints"].items()}
        self.refs = [e for e in self.spec["edits"] if "relocation" in e]

    def review(self):
        return check_layout(self.spec, self.spec["moduleBytes"], self.addresses)

    def test_pinned_input(self):
        validate_manifest(self.raw)
        with self.assertRaises(ValueError):
            validate_manifest(self.raw + b" ")

    def test_complete_and_repeated_symbol(self):
        detail = self.review()
        self.assertEqual(len(detail["entrypoints"]), 23)
        self.assertEqual(len(detail["references"]), 24)
        self.assertFalse(any(r["moved"] for r in detail["entrypoints"]))
        self.assertFalse(detail["candidateBytesVerified"])
        self.assertFalse(detail["deviceVerified"])
        repeated = [r for r in detail["references"] if r["target"] == "m8_hook_hide"]
        self.assertEqual(len({r["manifestIndex"] for r in repeated}), 2)
        self.assertEqual(detail["nonReferenceEdits"], ["ce_monitor_allocation"])

    def test_bad_offsets(self):
        self.refs[0]["offset"] = self.refs[1]["offset"]
        with self.assertRaises(ValueError):
            self.review()

    def test_missing_reference(self):
        del self.refs[0]["relocation"]
        with self.assertRaises(ValueError):
            self.review()

    def test_duplicate_entry(self):
        a, b = list(self.addresses)[:2]
        self.addresses[a] = self.addresses[b]
        with self.assertRaises(ValueError):
            self.review()

    def test_out_of_range_entry(self):
        self.addresses[next(iter(self.addresses))] = int(self.spec["moduleVA"], 16) + self.spec["moduleBytes"]
        with self.assertRaises(ValueError):
            self.review()

    def test_missing_entry(self):
        self.addresses.popitem()
        with self.assertRaises(ValueError):
            self.review()

    def test_changed_target(self):
        self.refs[0]["relocation"]["targetSymbol"] = "unknown"
        with self.assertRaises(ValueError):
            self.review()

    def test_swapped_references_are_not_a_baseline(self):
        a, b = self.refs[:2]
        a["relocation"], b["relocation"] = b["relocation"], a["relocation"]
        self.assertNotEqual(self.spec, self.manifest)
        with self.assertRaises(ValueError):
            validate_manifest(json.dumps(self.spec).encode())


if __name__ == "__main__":
    unittest.main()
