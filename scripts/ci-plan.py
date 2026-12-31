#!/usr/bin/env python3
"""Decide what one attempt of the mirror's iOS run still has to do.

GitHub often has no free Mac and cancels a job after 15 minutes. The run is then
started again as a whole (scripts/ci-requeue.py), and this keeps everything that
already passed: each finished part leaves an artifact in the run, and artifacts
of a run belong to one commit, so a part is only skipped on the exact same code.

Reads the run's artifact names (one per line) on stdin and prints GITHUB_OUTPUT
lines: `shards` (UI parts still to run, as JSON), `build` and `device` (true or false).
"""
import argparse
import json
import re
import sys

UNIT = "passed-unit"
DEVICE = "passed-device"
PRODUCTS = "simulator-test-products"


def plan(artifacts, shard_count, ui_tests):
    passed = set()
    for name in artifacts:
        # passed-ui-2-4 = one Mac passed parts 2 and 4.
        if re.fullmatch(r"passed-ui(-\d+)+", name):
            passed.update(int(part) for part in name.split("-")[2:])
    shards = [n for n in range(1, shard_count + 1) if n not in passed] if ui_tests else []
    build = UNIT not in artifacts or (bool(shards) and PRODUCTS not in artifacts)
    return shards, build, DEVICE not in artifacts


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--shards", type=int, required=True)
    parser.add_argument("--ui-tests", choices=["full", "skip"], required=True)
    args = parser.parse_args()
    names = {line.strip() for line in sys.stdin if line.strip()}
    shards, build, device = plan(names, args.shards, args.ui_tests == "full")
    print("shards=" + json.dumps(shards, separators=(",", ":")))
    print("build=" + ("true" if build else "false"))
    print("device=" + ("true" if device else "false"))
