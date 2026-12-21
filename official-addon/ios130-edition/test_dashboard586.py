#!/usr/bin/env python3
"""Offline tests for the 586 dashboard transport (no device, no Flutter).

Tests experimental 586 with a simulated host and without Flutter, plus the
inert default build. The experimental fixture supplies the OTA state.
"""
import json
import os
import subprocess
from pathlib import Path

P = Path(__file__).resolve().parent
out = Path(os.environ.get("DASHBOARD586_TEST_OUT", P / "build/tests-dashboard586"))
out.mkdir(parents=True, exist_ok=True)


def run(name, cmd):
    r = subprocess.run(list(map(str, cmd)), capture_output=True, text=True, timeout=300)
    (out / (name + ".log")).write_text(r.stdout + r.stderr)
    if r.returncode:
        raise RuntimeError(name + " failed: " + r.stdout[-2000:] + r.stderr[-2000:])


def test(name, extra):
    run(name + "-build", ["xcrun", "clang", "-O1", "-g", "-fobjc-arc", "-fblocks",
                          "-Werror", "-fsanitize=address,undefined",
                          "-framework", "Foundation", "-I", P / "Embedded",
                          P / "Embedded/DashboardTransport586.m",
                          P / "Embedded/DashboardTransport586Tests.m",
                          *extra, "-o", out / name])
    run(name, [out / name])


groups = []
test("transport586", ["-DCHEATER_OTA586=1"])
groups.append("transport586")
test("transport586-host", ["-DCHEATER_OTA586=1", "-DTEST_FLUTTER=1"])
groups.append("transport586-host")
test("transport586-inert", [])
groups.append("transport586-inert")
(out / "report.json").write_text(
    json.dumps({"passed": True, "groups": groups, "deviceIO": False,
                "hardwareValidated": False}, indent=2) + "\n")
print("test_dashboard586: PASS (" + ", ".join(groups) + ")")
