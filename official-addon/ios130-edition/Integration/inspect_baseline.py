"""Read the two opt-in 586 receipts, or the separate ScanLab pair. Never print paths or raw JSON."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import subprocess
import tempfile
from uuid import UUID

RADIO = "r3-radio-baseline.json"
PRESENCE = "r3-source-presence.json"
PHASES = ("before", "background", "returned")
LIMIT = 120_000


def require(ok):
    if not ok:
        raise ValueError("invalid receipt")


def unique(items):
    result = dict(items)
    require(len(result) == len(items))
    return result


def timestamp(text):
    require(isinstance(text, str))
    dt = datetime.fromisoformat(text.replace("Z", "+00:00"))
    require(dt.tzinfo is not None)
    return dt.astimezone(timezone.utc)


def window(row):
    fields = {"milliseconds", "callbacks", "advances", "longestGapMS"}
    require(type(row) is dict and fields <= row.keys() <= fields | {"lastAdvanceMS"})
    require(all(type(n) is int and 0 <= n <= 2**63 - 1 for n in row.values()))
    length, count, gap = row["milliseconds"], row["advances"], row["longestGapMS"]
    require(count <= row["callbacks"] and gap <= length <= LIMIT)
    if count == 0:
        require("lastAdvanceMS" not in row and gap == length)
    else:
        last = row.get("lastAdvanceMS")
        # The last recorded advance partitions the interval into count gaps and a tail.
        require(last is not None and last <= length and length - last <= gap)
        require(last <= count * gap and gap <= max(last, length - last))
    return dict(row)


def classify(name, data):
    require(name in (RADIO, PRESENCE) and 0 < len(data) <= 2048)
    obj = json.loads(data.decode("utf-8"), object_pairs_hook=unique)
    require(type(obj) is dict)
    if name == PRESENCE:
        require(set(obj) == {"workbench", "sensor"} and all(type(v) is bool for v in obj.values()))
        state = {(True, True): "both", (True, False): "workbench-only",
                 (False, True): "sensor-only", (False, False): "neither"}
        return {"state": state[obj["workbench"], obj["sensor"]]}
    require(set(obj) == {"format", "end", *PHASES} and obj["format"] == "R3-ordinary-1")
    end = obj["end"]
    require(end in ("elapsed", "stopped", "interrupted", "unavailable"))
    stages = {key: window(obj[key]) for key in PHASES}
    total = sum(row["milliseconds"] for row in stages.values())
    require(total <= LIMIT and (total == LIMIT) == (end == "elapsed"))
    front, bg, after = (stages[key] for key in PHASES)
    if end != "elapsed":
        state = "incomplete"
    elif not front["milliseconds"] or not front["advances"]:
        state = "no-foreground-reference"
    elif not bg["milliseconds"]:
        state = "no-background-window"
    elif not bg["callbacks"]:
        state = "no-background-callback"
    elif not bg["advances"]:
        state = "no-background-advance"
    elif bg["longestGapMS"] >= 10_000:
        state = "background-gap-at-least-10s"
    else:
        state = "background-advance-observed"
    return {"state": state, "end": end, "windows": stages,
            "returnedWithAdvance": after["milliseconds"] > 0 and after["advances"] > 0}


LAB = {"ordinary": "r3-scan-ordinary.json", "live": "r3-scan-live.json"}


def classify_lab(name, data):
    require(0 < len(data) <= 2048)
    obj = json.loads(data.decode("utf-8"), object_pairs_hook=unique)
    require(type(obj) is dict)
    fields = {"format", "mode", "continuity", "radio"}
    require(obj.get("mode") in LAB and LAB[obj["mode"]] == name)
    if obj.get("format") == "R3-comparison-2":
        require(set(obj) == fields | {"pair"})
        pair = obj["pair"]
        require(type(pair) is str and len(pair) == 36)
        parsed = UUID(pair)
        require(str(parsed).upper() == pair and parsed.version == 4)
    else:
        require(obj.get("format") == "R3-comparison-1" and set(obj) == fields)
        pair = None
    require(type(obj["continuity"]) is bool)
    result = classify(RADIO, json.dumps(obj["radio"]).encode())
    result["_pair"] = pair
    if not obj["continuity"]:
        result["state"] = "observation-interrupted"
    return result


def spanning_gap(windows):
    """Bounds in recorded milliseconds from the last pre-background advance through the first return."""
    before, bg, after = (windows[k] for k in PHASES)
    previous_tail = before["milliseconds"] - before["lastAdvanceMS"]

    def first_bounds(row):
        # The first event plus n-1 gaps sum to the last event time. Each gap is at most g.
        last, n, g = row["lastAdvanceMS"], row["advances"], row["longestGapMS"]
        return max(0, last - (n - 1) * g), min(last, g)

    returned = first_bounds(after)
    if bg["advances"] == 0:
        low, high = (previous_tail + bg["milliseconds"] + t for t in returned)
    else:
        leading = first_bounds(bg)
        tail = bg["milliseconds"] - bg["lastAdvanceMS"]
        low, high = (max(bg["longestGapMS"], previous_tail + leading[i], tail + returned[i]) for i in (0, 1))
    return {"lowerMS": low, "upperMS": high,
            "under10s": True if high < 10000 else False if low >= 10000 else None}


def comparison(ordinary, live):
    # Reject short windows and invalid controls. Never infer sensor accuracy or background privileges.
    for result in (ordinary, live):
        if result.get("end") != "elapsed" or result["state"] == "observation-interrupted":
            return {"state": "incomplete"}
        windows = result["windows"]
        if any(not windows[k]["advances"] for k in ("before", "returned")):
            return {"state": "missing-foreground-control"}
        if any(abs(windows[k]["milliseconds"] - expected) > 5000
               for k, expected in zip(PHASES, (20000, 80000, 20000))):
            return {"state": "outside-timing-plan"}
    if not ordinary.get("_pair") or not live.get("_pair"):
        return {"state": "unpaired"}
    if ordinary["_pair"] != live["_pair"]:
        return {"state": "different-pair"}
    baseline, candidate = (r["windows"]["background"] for r in (ordinary, live))
    return {"state": "matched-windows",
            "longestGapReductionMS": baseline["longestGapMS"] - candidate["longestGapMS"],
            "liveGapUnder10s": candidate["longestGapMS"] < 10000,
            "spanningGap": {"ordinary": spanning_gap(ordinary["windows"]),
                            "live": spanning_gap(live["windows"])}}


def snapshot(name, metadata, read, since, now):
    if metadata is None:
        return {"state": "not-saved"}
    try:
        saved = timestamp(metadata["lastModDate"])
        size = metadata["size"]
        require(type(size) is int and 0 < size <= 2048)
        if not since < saved <= now:
            return {"state": "outside-window"}
        data = read()
        require(len(data) == size)
        parse = classify_lab if name in LAB.values() else classify
        return {"savedAt": saved.isoformat(), **parse(name, data)}
    except (ValueError, KeyError, TypeError, RecursionError, OverflowError):
        return {"state": "invalid"}


def inspect_device(device, bundle, since, *, lab=False):
    names = LAB if lab else {"radio": RADIO, "preview": PRESENCE}
    with tempfile.TemporaryDirectory(prefix="r3-check-") as private:
        def run(*args):
            subprocess.run(["xcrun", "devicectl", "device", *args, "--device", device,
                            "--domain-type", "appDataContainer", "--domain-identifier", bundle,
                            "--timeout", "20"], check=True, timeout=25, capture_output=True)
        def listing(tag):
            path = Path(private, tag)
            run("info", "files", "--subdirectory", "tmp", "--no-recurse", "--json-output", str(path))
            files = json.loads(path.read_bytes())["result"]["files"]
            require(isinstance(files, list))
            return unique([(f["name"], f["metadata"]) for f in files if f["name"] in names.values()])
        def copy(name):
            path = Path(private, name)
            run("copy", "from", "--source", "tmp/" + name, "--destination", str(path))
            require(not path.is_symlink() and path.is_file())
            with path.open("rb") as stream:
                return stream.read(2049)
        start = listing("start.json")
        now = datetime.now(timezone.utc)
        result = {}
        for kind, name in names.items():
            result[kind] = snapshot(name, start.get(name), lambda: copy(name), since, now)
        end = listing("end.json")
        for kind, name in names.items():
            if start.get(name) != end.get(name):
                result[kind] = {"state": "changed-during-read"}
        if lab:
            result["comparison"] = comparison(result["ordinary"], result["live"])
            for kind in LAB:
                result[kind].pop("_pair", None)
        return {"checkedAt": now.isoformat(), **result}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--since", type=timestamp, required=True, help="ISO 8601 with UTC offset after installation")
    parser.add_argument("--lab", action="store_true", help="read the isolated ScanLab pair only")
    args = parser.parse_args()
    try:
        print(json.dumps(inspect_device(args.device, args.bundle, args.since, lab=args.lab), sort_keys=True))
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, OverflowError):
        raise SystemExit("Receipt access unavailable. Check device, unlock state and app identity.") from None
