#!/usr/bin/env python3
"""Tests for the CI's own decisions: what to skip, share out and restart."""
import importlib.util
import pathlib
import subprocess
import unittest

HERE = pathlib.Path(__file__).parent


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), HERE / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


full_plan = load("ci-plan").plan
plan = lambda *args: full_plan(*args)[:2]
helper = load("ci-shard-help")
share = helper.share
requeue = load("ci-requeue")
NO_MAC = ["The job was not acquired by Runner of type hosted even after multiple attempts"]


def ui(part, state):
    status, conclusion, steps = {
        "waiting": ("queued", None, []), "lost": ("completed", "cancelled", []),
        "running": ("in_progress", None, [1]), "passed": ("completed", "success", [1]),
        "failed": ("completed", "failure", [1])}[state]
    return {"id": part, "name": f"Simulator tests (ui-{part})", "status": status, "conclusion": conclusion, "steps": steps, "labels": ["macos-26"]}


class Plan(unittest.TestCase):
    def test_first_attempt_does_everything(self):
        self.assertEqual(plan(set(), 4, True), ([1, 2, 3, 4], True))

    def test_only_missing_parts_and_no_rebuild(self):
        self.assertEqual(plan({"passed-unit", "simulator-test-products", "passed-ui-1-3"}, 4, True), ([2, 4], False))

    def test_everything_passed(self):
        self.assertEqual(plan({"passed-unit", "passed-ui-1-3", "passed-ui-2", "passed-ui-4"}, 4, True), ([], False))

    def test_unit_tests_not_passed_means_build(self):
        self.assertEqual(plan({"simulator-test-products"}, 4, True), ([1, 2, 3, 4], True))

    def test_lost_build_is_made_again(self):
        self.assertEqual(plan({"passed-unit"}, 4, True), ([1, 2, 3, 4], True))

    def test_light_check(self):
        self.assertEqual(plan({"passed-unit"}, 4, False), ([], False))
        self.assertEqual(plan(set(), 4, False), ([], True))

    def test_result_artifacts_are_not_proof(self):
        self.assertEqual(plan({"ios-simulator-results-ui-1", "passed-ui-", "passed-ui-x"}, 4, True)[0], [1, 2, 3, 4])


    def test_iphone_compile_needs_its_own_proof(self):
        self.assertTrue(full_plan({"passed-unit", "ios-device-compile-log"}, 4, False)[2])
        self.assertFalse(full_plan({"passed-device"}, 4, False)[2])


class EndEarly(unittest.TestCase):
    ALL = {"passed-unit", "passed-device", "simulator-test-products", "passed-ui-1-3", "passed-ui-2-4"}

    def test_everything_passed_and_a_job_still_waits(self):
        self.assertTrue(requeue.nothing_left(self.ALL, True, False, [ui(1, "running"), ui(3, "waiting")]))

    def test_nobody_waits(self):
        self.assertFalse(requeue.nothing_left(self.ALL, True, False, [ui(1, "running"), ui(3, "lost")]))

    def test_any_missing_proof_keeps_the_run_going(self):
        for name in self.ALL - {"simulator-test-products"}:
            self.assertFalse(requeue.nothing_left(self.ALL - {name}, True, False, [ui(3, "waiting")]), name)


class Share(unittest.TestCase):
    def test_each_lost_part_goes_to_exactly_one_mac(self):
        for states in (["running", "lost", "passed", "waiting"], ["passed", "lost", "lost", "lost"], ["running"] * 4):
            jobs = [ui(i + 1, s) for i, s in enumerate(states)]
            up = [i + 1 for i, s in enumerate(states) if s in ("running", "passed")]
            taken = sorted(p for own in up for p in share(jobs, own))
            self.assertEqual(taken, [i for i in range(1, 5) if i not in up])

    def test_a_failed_part_is_not_run_elsewhere(self):
        self.assertEqual(share([ui(1, "running"), ui(2, "failed")], 1), [])

    def test_passed_parts_come_only_from_proof(self):
        names = ["passed-ui-1-4", "passed-unit", "ios-simulator-results-ui-2", "passed-ui-13"]
        self.assertEqual([p for p in range(1, 5) if helper.has_passed(names, p)], [1, 4])

    def test_who_has_no_mac(self):
        self.assertEqual([helper.has_no_mac(ui(1, s)) for s in ("waiting", "lost", "running", "passed", "failed")],
                         [True, True, False, False, False])
        self.assertTrue(helper.has_no_mac({"id": 9, "name": "Simulator tests (ui-1)", "status": "completed", "conclusion": "failure", "steps": [], "labels": ["macos-26"]}))
        self.assertFalse(helper.has_no_mac({"id": 10, "name": "Simulator tests (ui-1)", "status": "completed", "conclusion": "failure", "steps": [1], "labels": ["macos-26"]}))


class Restart(unittest.TestCase):
    def test_lost_jobs_restart(self):
        self.assertTrue(requeue.decide([ui(1, "passed"), ui(2, "lost")], {2: NO_MAC}, 1, False)[0])

    def test_failure_without_steps_restarts_only_for_no_mac(self):
        lost_failure = {"id": 2, "name": "Build and unit tests", "status": "completed", "conclusion": "failure", "steps": [], "labels": ["macos-26"]}
        self.assertTrue(requeue.decide([ui(1, "passed"), lost_failure], {2: NO_MAC}, 1, False)[0])
        self.assertFalse(requeue.decide([ui(1, "passed"), lost_failure], {2: ["Workflow validation error"]}, 1, False)[0])

    def test_real_failure_stops(self):
        self.assertFalse(requeue.decide([ui(1, "failed"), ui(2, "lost")], {2: NO_MAC}, 1, False)[0])

    def test_cancelled_by_a_person_stops(self):
        self.assertFalse(requeue.decide([ui(2, "lost")], {2: ["The run was canceled by @someone."]}, 1, False)[0])

    def test_newer_run_and_limit_stop(self):
        self.assertFalse(requeue.decide([ui(2, "lost")], {2: NO_MAC}, 1, True)[0])
        self.assertFalse(requeue.decide([ui(2, "lost")], {2: NO_MAC}, requeue.MAX_ATTEMPTS, False)[0])

    def test_restart_goes_through_the_plan_job(self):
        self.assertEqual(requeue.plan_job([ui(1, "lost"), {"id": 7, "name": "App inputs"}]), 7)

    def test_a_helper_run_is_not_a_newer_run(self):
        self.assertFalse(requeue.is_newer({"id": 1}, {"id": 2, "display_title": "Restart run 1 (no Mac was free)"}))
        self.assertTrue(requeue.is_newer({"id": 1}, {"id": 2, "display_title": "iOS"}))


class Shards(unittest.TestCase):
    def test_every_ui_test_class_is_in_exactly_one_part(self):
        seen = []
        for part in "1234":
            seen += subprocess.run(["bash", HERE / "ui-test-shard.sh", part, "4"], check=True, capture_output=True, text=True).stdout.split()
        classes = [f.stem for f in (HERE.parent / "UITests").glob("*.swift") if f"class {f.stem}" in f.read_text()]
        self.assertEqual(sorted(seen), sorted(f"-only-testing:KeelMobileUITests/{c}" for c in classes))


class Names(unittest.TestCase):
    def test_workflow_and_scripts_agree(self):
        for path in (HERE.parent / "ci/mirror/ios.yml", HERE.parent / ".github/workflows/ios.yml"):
            if path.exists():
                text = path.read_text()
                self.assertIn(f"name: {helper.DEVICE_JOB}\n", text)
                self.assertIn("name: Simulator tests (ui-${{ matrix.shard }})\n", text)
                self.assertIn(f"  fingerprint:\n    if: ${{{{ !inputs.requeue_run && (!inputs.model_smoke || inputs.model_smoke == 'none') }}}}\n    name: {requeue.PLAN_JOB}\n", text)
                self.assertIn(f"--shards {requeue.SHARDS} ", text)
                self.assertIn(f"format('{requeue.HELPER_TITLE} run ", text)
                return
        self.fail("no workflow file")


if __name__ == "__main__":
    unittest.main()
