import json
import unittest
from unittest.mock import Mock, patch
from pathlib import Path

import inspect_baseline as check


def counts(ms, advances=0, last=None, gap=None, callbacks=None):
    row = dict(milliseconds=ms, advances=advances, callbacks=callbacks if callbacks is not None else advances,
               longestGapMS=ms if gap is None else gap)
    if last is not None:
        row["lastAdvanceMS"] = last
    return row


def sample():
    return dict(format="R3-ordinary-1", end="elapsed", before=counts(20000, 3, 15000, 5000),
                background=counts(80000), returned=counts(20000, 1, 2000, 18000))


def radio(record):
    return check.classify(check.RADIO, json.dumps(record).encode())


class BaselineTests(unittest.TestCase):
    def test_preview_is_strict_boolean_pair(self):
        for index, expected in enumerate(["neither", "sensor-only", "workbench-only", "both"]):
            raw = json.dumps(dict(workbench=bool(index & 2), sensor=bool(index & 1))).encode()
            self.assertEqual(check.classify(check.PRESENCE, raw), {"state": expected})
        for raw in [b'{"sensor":1,"workbench":true}', b'{"workbench":true}',
                    b'{"sensor":true,"workbench":false,"sensor":false}',
                    b'{"workbench":true,"sensor":true,"text":"private"}', b"x" * 2049]:
            with self.assertRaises(ValueError):
                check.classify(check.PRESENCE, raw)

    def test_missing_foreground_does_not_imply_background_failure(self):
        s = sample()
        s["before"] = counts(20000)
        self.assertEqual(radio(s)["state"], "no-foreground-reference")
        s = sample()
        s.update(background=counts(0), returned=counts(100000))
        self.assertEqual(radio(s)["state"], "no-background-window")

    def test_silence_repeats_and_boundary(self):
        s = sample()
        self.assertEqual(radio(s)["state"], "no-background-callback")
        s["background"]["callbacks"] = 9
        self.assertEqual(radio(s)["state"], "no-background-advance")
        for gap, expected in [(10000, "background-gap-at-least-10s"), (9999, "background-advance-observed")]:
            s["background"] = counts(80000, 9, 75000, gap)
            self.assertEqual(radio(s)["state"], expected)

    def test_no_return_and_interruption(self):
        s = sample()
        s.update(background=counts(100000), returned=counts(0))
        self.assertFalse(radio(s)["returnedWithAdvance"])
        for reason in ["stopped", "interrupted", "unavailable"]:
            s.update(end=reason, background=counts(10))
            self.assertEqual(radio(s)["state"], "incomplete")

    def test_invalid_shape_time_and_progress(self):
        for row in [counts(79999), counts(80000, 1), counts(80000, 2, 10000, 40000),
                    counts(80000, 1, 80001, 80000), counts(80000, 2, 80000, 100),
                    counts(80000, 2, 50000, 30000, 1), counts(80000, last=1),
                    counts(80000, gap=70000), counts(80000, callbacks=True),
                    counts(80000, callbacks=-1), dict(counts(80000), id=42)]:
            s = sample()
            s["background"] = row
            with self.assertRaises(ValueError):
                radio(s)
        for change in [dict(format="future"), dict(end="unknown"), dict(end="stopped"), dict(raw="secret")]:
            with self.assertRaises(ValueError):
                radio(dict(sample(), **change))

    def test_stale_and_size_mismatch(self):
        when = check.timestamp("2026-12-17T16:45:33+08:00")
        now = check.timestamp("2026-12-17T08:50:00Z")
        read = Mock(return_value=b"private")
        for saved in ["2026-12-17T08:45:33Z", "2026-12-17T08:50:01Z"]:
            result = check.snapshot(check.RADIO, dict(size=20, lastModDate=saved), read, when, now)
            self.assertEqual(result, {"state": "outside-window"})
        read.assert_not_called()
        self.assertEqual(check.snapshot(check.RADIO, dict(size=5, lastModDate=now.isoformat()), read, when, now),
                         {"state": "invalid"})
        self.assertEqual(check.snapshot(check.RADIO, None, read, when, now), {"state": "not-saved"})

    def test_lab_requires_matched_mode_and_continuity(self):
        def parse(mode, record, ok=True):
            raw = json.dumps(dict(format="R3-comparison-1", mode=mode, continuity=ok, radio=record)).encode()
            return check.classify_lab(check.LAB["live"], raw)
        for mode in ["ordinary", "unknown"]:
            with self.assertRaises(ValueError):
                parse(mode, sample())
        with self.assertRaises(ValueError):
            parse("live", sample(), 1)
        invalid = parse("live", sample(), False)
        self.assertEqual(invalid["state"], "observation-interrupted")
        self.assertEqual(check.comparison(radio(sample()), invalid)["state"], "incomplete")

    def test_lab_comparison_requires_control_and_duration(self):
        ordinary = radio(sample())
        for gap in [9999, 10000]:
            live = radio(dict(sample(), background=counts(80000, 10, 75000, gap)))
            result = check.comparison(dict(ordinary, _pair="fixture"), dict(live, _pair="fixture"))
            self.assertEqual(result["longestGapReductionMS"], 80000 - gap)
            self.assertEqual(result["liveGapUnder10s"], gap < 10000)
        short = dict(sample(), background=counts(10000), returned=counts(90000, 1, 2000, 88000))
        self.assertEqual(check.comparison(ordinary, radio(short))["state"], "outside-timing-plan")
        missing = dict(sample(), returned=counts(20000))
        self.assertEqual(check.comparison(radio(missing), ordinary)["state"], "missing-foreground-control")
        self.assertEqual(check.comparison(ordinary, {"state": "not-saved"})["state"], "incomplete")

    def test_combines_crossing_gaps_without_overstating_a_pass(self):
        baseline = dict(radio(sample()), _pair="fixture")
        def compare(bg, returned):
            candidate = dict(radio(dict(sample(), background=bg, returned=returned)), _pair="fixture")
            return check.comparison(baseline, candidate)
        result = compare(counts(80000, 10, 75000, 7500), counts(20000, 1, 5000, 15000))
        self.assertTrue(result["liveGapUnder10s"])
        self.assertEqual(result["spanningGap"]["ordinary"],
                         {"lowerMS": 87000, "upperMS": 87000, "under10s": False})
        self.assertEqual(result["spanningGap"]["live"],
                         {"lowerMS": 12500, "upperMS": 12500, "under10s": False})
        result = compare(counts(80000, 19, 76000, 4000), counts(20000, 1, 5999, 14001))
        self.assertEqual(result["spanningGap"]["live"]["under10s"], True)
        result = compare(counts(80000, 19, 76000, 4000), counts(20000, 1, 6000, 14000))
        self.assertEqual(result["spanningGap"]["live"],
                         {"lowerMS": 10000, "upperMS": 10000, "under10s": False})
        result = compare(counts(80000, 20, 76000, 6000), counts(20000, 4, 18000, 5000))
        self.assertEqual(result["spanningGap"]["live"],
                         {"lowerMS": 7000, "upperMS": 11000, "under10s": None})

    def test_bounds_enclose_every_observation_in_small_windows(self):
        # Enumerate equal-time events, boundary events and empty backgrounds independently.
        from itertools import combinations_with_replacement
        def events(limit):
            return [seq for n in range(1, 4) for seq in combinations_with_replacement(range(limit + 1), n)]
        def stats(seq, duration):
            points = (0, *seq, duration)
            gap = max(b - a for a, b in zip(points, points[1:]))
            return counts(duration, len(seq), seq[-1] if seq else None, gap)
        for middle in [()] + events(6):
            for final in events(4):
                windows = dict(before=stats((2,), 4), background=stats(middle, 6), returned=stats(final, 4))
                points = (-2, *middle, 6 + final[0])
                actual = max(b - a for a, b in zip(points, points[1:]))
                interval = check.spanning_gap(windows)
                self.assertLessEqual(interval["lowerMS"], actual)
                self.assertGreaterEqual(interval["upperMS"], actual)

    def test_batch_and_source_binding(self):
        key = "79D90137-CC61-4854-AD10-E76F8CB88B16"
        def parse(mode, pair=key, **extra):
            obj = dict(format="R3-comparison-2", mode=mode, pair=pair, continuity=True, radio=sample())
            obj.update(extra)
            return check.classify_lab(check.LAB[mode], json.dumps(obj).encode())
        baseline, live = parse("ordinary"), parse("live")
        self.assertEqual(check.comparison(baseline, live)["state"], "matched-windows")
        other = parse("live", "915FF64E-2AA1-4BF5-B52B-BDA5416D0AFF")
        self.assertEqual(check.comparison(baseline, other), {"state": "different-pair"})
        for pair in [None, 3, "", key.lower(), "00000000-0000-0000-0000-000000000000"]:
            with self.assertRaises(ValueError):
                parse("live", pair)
        with self.assertRaises(ValueError):
            parse("ordinary", source="not allowed")

    def test_old_pair_has_no_verified_source(self):
        def old(mode):
            obj = dict(format="R3-comparison-1", mode=mode, continuity=True, radio=sample())
            return check.classify_lab(check.LAB[mode], json.dumps(obj).encode())
        self.assertEqual(check.comparison(old("ordinary"), old("live")), {"state": "unpaired"})
        self.assertEqual(check.comparison(old("ordinary"), radio(sample())), {"state": "unpaired"})

    def test_export_hides_batch_and_requires_pair(self):
        pair = "79D90137-CC61-4854-AD10-E76F8CB88B16"
        payload = {name: json.dumps(dict(format="R3-comparison-2", mode=mode, pair=pair,
                                         continuity=True, radio=sample())).encode() for mode, name in check.LAB.items()}
        def fake(args, **kwargs):
            if "--json-output" in args:
                path = Path(args[args.index("--json-output") + 1])
                files = [dict(name=n, metadata=dict(lastModDate="2025-01-01T00:00:00Z", size=len(data)))
                         for n, data in payload.items()]
                path.write_text(json.dumps(dict(result=dict(files=files))))
            else:
                name = Path(args[args.index("--source") + 1]).name
                Path(args[args.index("--destination") + 1]).write_bytes(payload[name])
        with patch.object(check.subprocess, "run", side_effect=fake):
            result = check.inspect_device("phone", "lab", check.timestamp("2024-01-01T00:00:00Z"), lab=True)
        self.assertEqual(result["comparison"]["state"], "matched-windows")
        self.assertNotIn(pair, json.dumps(result))
        self.assertNotIn("_pair", json.dumps(result))
        self.assertEqual(check.comparison(radio(sample()), radio(sample())), {"state": "unpaired"})

    def test_changed_during_copy_and_unrelated_files(self):
        raw = b'{"workbench":true,"sensor":false}'
        saved = "2025-01-01T00:00:00Z"
        def fake(args, **kwargs):
            if "--json-output" in args:
                dest = Path(args[args.index("--json-output") + 1])
                metadata = dict(lastModDate=saved, size=len(raw) + int(dest.name == "end.json"))
                files = [dict(name=check.PRESENCE, metadata=metadata), dict(name="ignore")]
                dest.write_text(json.dumps(dict(result=dict(files=files))))
            else:
                self.assertEqual(args[args.index("--source") + 1], "tmp/" + check.PRESENCE)
                Path(args[args.index("--destination") + 1]).write_bytes(raw)
        with patch.object(check.subprocess, "run", side_effect=fake):
            result = check.inspect_device("phone", "app", check.timestamp("2024-01-01T00:00:00Z"))
        self.assertEqual(result["preview"], {"state": "changed-during-read"})
        self.assertEqual(result["radio"], {"state": "not-saved"})


if __name__ == "__main__":
    unittest.main()
