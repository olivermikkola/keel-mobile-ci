#!/usr/bin/env python3
"""Which UI parts a Mac that finished its own part should also run.

Parts whose job never got a Mac are shared out between the Macs that did get
one, by position, so the Macs need not talk to each other. If two views differ
for a moment, a part runs twice or is left for the restart; none is lost.

The Mac that ran the unit tests does the same for the iPhone compile.

Usage: ci-shard-help.py <own part>   prints the parts to run as well
       ci-shard-help.py device       writes help=true|false to GITHUB_OUTPUT
       ci-shard-help.py done <part>  exits 0 if a Mac already passed that part in
                                     this run (its artifact says so), else 1
"""
import json
import os
import re
import subprocess
import sys

DEVICE_JOB = "Unsigned iPhone compile"


def has_no_mac(job):
    if job["steps"] or job["status"] == "in_progress":
        return False
    return job["status"] != "completed" or job["conclusion"] in ("cancelled", "failure")


def share(jobs, own):
    working, waiting = [], []
    for job in jobs:
        match = re.fullmatch(r"Simulator tests \(ui-(\d+)\)", job["name"])
        if not match:
            continue
        part = int(match.group(1))
        if has_no_mac(job):
            waiting.append(part)
        elif job["steps"] or job["status"] == "in_progress":
            working.append(part)
    if own not in working:
        working.append(own)
    working.sort()
    return sorted(waiting)[working.index(own)::len(working)]


def has_passed(artifacts, part):
    """passed-ui-2-4 = one Mac passed parts 2 and 4 of this run."""
    return any(re.fullmatch(r"passed-ui(-\d+)+", name) and str(part) in name.split("-")[2:] for name in artifacts)


def this_run(path):
    env = os.environ
    path = f"repos/{env['GITHUB_REPOSITORY']}/actions/runs/{env['GITHUB_RUN_ID']}/{path}?per_page=100"
    return json.loads(subprocess.run(["gh", "api", path], check=True, capture_output=True, text=True).stdout)


def this_attempt():
    return this_run(f"attempts/{os.environ['GITHUB_RUN_ATTEMPT']}/jobs")["jobs"]


if __name__ == "__main__":
    if sys.argv[1] == "device":
        needed = any(job["name"] == DEVICE_JOB and has_no_mac(job) for job in this_attempt())
        with open(os.environ["GITHUB_OUTPUT"], "a") as out:
            out.write(f"help={'true' if needed else 'false'}\n")
        print("The iPhone compile has no Mac: doing it here." if needed else "The iPhone compile has a Mac.")
    elif sys.argv[1] == "done":
        names = [a["name"] for a in this_run("artifacts")["artifacts"] if not a["expired"]]
        sys.exit(0 if has_passed(names, int(sys.argv[2])) else 1)
    else:
        print(*share(this_attempt(), int(sys.argv[1])))
