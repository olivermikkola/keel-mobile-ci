#!/usr/bin/env python3
"""Start a mirror run again when GitHub had no Mac for some of its jobs.

  ci-requeue.py ask    last job of a run: if jobs were lost only because no Mac
                       was free, start a helper run (a run cannot restart itself
                       while it is still going)
  ci-requeue.py finish a Mac that is done: if every part has passed and jobs only
                       wait for a Mac they no longer need, start a helper run that
                       ends this one; its next attempt then has nothing left to do
  ci-requeue.py rerun  the helper run: wait until that run has ended (or end it,
                       after `finish`), then restart it

A real failure, a cancelled run or a run replaced by a newer one is never
restarted. Uses `gh` with GITHUB_TOKEN; `rerun` needs actions: write.
"""
import importlib.util
import json
import os
import subprocess
import sys
import time

LOST = "not acquired by Runner"
MAX_ATTEMPTS = 10
SHARDS = 4
PLAN_JOB = "App inputs"  # every Mac job depends on it
HELPER_TITLE = "Restart"  # start of the helper's run-name in ios.yml


def gh(*args):
    out = subprocess.run(["gh", "api", *args], check=True, capture_output=True, text=True).stdout
    return json.loads(out) if out.strip() else None


def decide(jobs, annotations, attempt, newer_run):
    """(restart?, reason). `annotations` maps a job id to its messages."""
    lost = []
    for job in jobs:
        result = job["conclusion"]
        if result in (None, "success", "skipped", "neutral"):
            continue
        if result in ("cancelled", "failure") and not job["steps"] and any(LOST in m for m in annotations.get(job["id"], [])):
            lost.append(job["name"])
        else:
            return False, f"{job['name']}: {result}, and not for lack of a Mac"
    if not lost:
        return False, "no job was lost"
    if newer_run:
        return False, "a newer run on this branch replaces this one"
    if attempt >= MAX_ATTEMPTS:
        return False, f"no Mac after {attempt} attempts: {', '.join(lost)}"
    return True, f"no Mac was free for: {', '.join(lost)}"


def is_newer(run, other):
    return other["id"] > run["id"] and not other["display_title"].startswith(HELPER_TITLE)


def nothing_left(artifacts, ui_tests, device_passed, jobs):
    """True when all proof is in and at least one job still waits for a Mac."""
    spec = importlib.util.spec_from_file_location("ci_plan", os.path.join(os.path.dirname(os.path.abspath(__file__)), "ci-plan.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    shards, build, device = module.plan(artifacts, SHARDS, ui_tests)
    macs = [j for j in jobs if j["labels"] and j["labels"][0].startswith("macos") and j["status"] != "completed"]
    return not shards and not build and (device_passed or not device) and any(not j["steps"] and j["status"] != "in_progress" for j in macs)


def finish(repo, run_id, attempt):
    names = {a["name"] for a in gh(f"repos/{repo}/actions/runs/{run_id}/artifacts?per_page=100")["artifacts"] if not a["expired"]}
    jobs = gh(f"repos/{repo}/actions/runs/{run_id}/attempts/{attempt}/jobs?per_page=100")["jobs"]
    if not nothing_left(names, os.environ["UI_TESTS"] == "full", os.environ["DEVICE_PASSED"] == "true", jobs):
        print("Nothing to end early.")
        return
    print("::notice title=Ending early::Every part has passed; the jobs still waiting for a Mac are not needed")
    start_helper(repo, gh(f"repos/{repo}/actions/runs/{run_id}")["head_branch"], run_id, attempt, end=True)


def start_helper(repo, branch, run_id, attempt, end=False):
    gh("-X", "POST", f"repos/{repo}/actions/workflows/ios.yml/dispatches", "-f", f"ref={branch}",
       "-f", f"inputs[requeue_run]={run_id}", "-f", f"inputs[requeue_attempt]={attempt}",
       "-f", f"inputs[requeue_end]={'yes' if end else ''}")


def ask(repo, run_id, attempt):
    run = gh(f"repos/{repo}/actions/runs/{run_id}")
    jobs = gh(f"repos/{repo}/actions/runs/{run_id}/attempts/{attempt}/jobs?per_page=100")["jobs"]
    notes = {}
    for job in jobs:
        if job["conclusion"] in ("cancelled", "failure") and not job["steps"]:
            found = gh(f"repos/{repo}/check-runs/{job['id']}/annotations")
            notes[job["id"]] = [a["message"] or "" for a in found]
    others = gh("-X", "GET", f"repos/{repo}/actions/workflows/ios.yml/runs",
                "-f", f"branch={run['head_branch']}", "-F", "per_page=30")["workflow_runs"]
    restart, reason = decide(jobs, notes, attempt, any(is_newer(run, o) for o in others))
    print(f"::notice title=Restart: {'yes' if restart else 'no'}::{reason} ({os.environ.get('NEEDS', '')})")
    if restart:
        start_helper(repo, run["head_branch"], run_id, attempt)


def plan_job(jobs):
    return next(job["id"] for job in jobs if job["name"] == PLAN_JOB)


def rerun(repo, run_id, attempt):
    end = os.environ.get("TARGET_END") == "yes"
    for _ in range(60):
        run = gh(f"repos/{repo}/actions/runs/{run_id}")
        if run["run_attempt"] != attempt:
            print("Someone already restarted it.")
            return
        if run["status"] == "completed":
            jobs = gh(f"repos/{repo}/actions/runs/{run_id}/attempts/{attempt}/jobs?per_page=100")["jobs"]
            # Not the run's own /rerun: that deletes its artifacts, which are the
            # proof of what passed, and everything would run again. Restarting the
            # plan job restarts every job that depends on it and keeps them.
            gh("-X", "POST", f"repos/{repo}/actions/jobs/{plan_job(jobs)}/rerun")
            print(f"Restarted {run['html_url']} (attempt {attempt + 1}).")
            return
        if end:
            # Give the Mac that asked a moment to finish its own last steps.
            time.sleep(60)
            gh("-X", "POST", f"repos/{repo}/actions/runs/{run_id}/cancel")
            end = False
        time.sleep(10)
    sys.exit("The run did not end within 10 minutes; restart it by hand.")


if __name__ == "__main__":
    action = {"ask": ask, "finish": finish, "rerun": rerun}[sys.argv[1]]
    action(os.environ["GITHUB_REPOSITORY"], int(os.environ["TARGET_RUN"]), int(os.environ["TARGET_ATTEMPT"]))
