import datetime as dt
import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location(
    "bridge", Path(__file__).with_name("testflight-m5-bridge.py")
)
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)

sha = "a" * 40
since = dt.datetime(2026, 12, 1, tzinfo=dt.timezone.utc)
candidate = dict(id=456, workflow_id=123, path=bridge.WORKFLOW_PATH, event="workflow_dispatch",
                 repository={"id": bridge.REPO_ID}, head_repository={"id": bridge.REPO_ID},
                 actor={"id": bridge.OWNER_ID}, triggering_actor={"id": bridge.OWNER_ID},
                 run_attempt=1, head_branch="main", head_sha=sha, status="completed",
                 conclusion="success", created_at="2026-12-17T00:00:00Z")


class TestBridge(unittest.TestCase):
    def test_owner_manual_exact_head_success(self):
        self.assertTrue(bridge.approved(candidate, sha, 123, since))

    def test_untrusted_runs_fail_closed(self):
        for field, value in [
            ("actor", {"id": 7}), ("triggering_actor", {"id": 7}),
            ("run_attempt", 2), ("event", "pull_request"), ("head_branch", "feature"),
            ("head_sha", "wrong"), ("path", "other"), ("workflow_id", 0),
            ("status", "queued"), ("conclusion", "failure"), ("repository", {"id": 7}),
            ("head_repository", {"id": 7}), ("created_at", "2026-11-30T00:00:00Z"),
        ]:
            with self.subTest(field=field):
                self.assertFalse(bridge.approved(candidate | {field: value}, sha, 123, since))

    def test_success_without_unique_validated_job_is_not_accepted(self):
        job = dict(name=bridge.JOB, head_sha=sha, status="completed", conclusion="success")
        local = job | {"name": "M5 local export only"}
        release = job | {"name": "M5 authorized TestFlight release"}
        self.assertEqual(bridge.confirmed_mode([job, local], sha), "export-local")
        self.assertEqual(bridge.confirmed_mode([job, release], sha), "upload-local")
        self.assertIsNone(bridge.confirmed_mode([job], sha))
        self.assertIsNone(bridge.confirmed_mode([job, local, release], sha))
        self.assertIsNone(bridge.confirmed_mode([job, job, local], sha))
        self.assertIsNone(bridge.confirmed_mode([job, local | {"conclusion": "skipped"}], sha))

    def test_changed_main_rejects_before_any_signing(self):
        with patch.object(bridge, "api", return_value={"commit": {"sha": "changed"}}):
            with self.assertRaisesRegex(ValueError, "main does not match"):
                bridge.process(Path("."), sha, since, Path("."), False)

    def test_dry_run_and_existing_claim_never_sign(self):
        job = dict(name=bridge.JOB, head_sha=sha, status="completed", conclusion="success")
        responses = [
            {"protected": True, "commit": {"sha": sha}},
            {"id": 123, "path": bridge.WORKFLOW_PATH},
            {"workflow_runs": [{"id": 456}]},
            candidate, {"jobs": [job, job | {"name": "M5 local export only"}]},
        ]
        with tempfile.TemporaryDirectory() as root:
            state = Path(root)
            with patch.object(bridge, "api", side_effect=responses), patch.object(bridge.sp, "run") as run:
                bridge.process(Path("."), sha, since, state, True)
                run.assert_not_called()
                self.assertFalse((state / "456.started").exists())
            (state / "456.started").touch()
            with patch.object(bridge, "api", side_effect=responses[:3]), patch.object(bridge.sp, "run") as run:
                bridge.process(Path("."), sha, since, state, False)
                run.assert_not_called()



    def test_pending_status_failure_does_not_claim_or_sign(self):
        job = dict(name=bridge.JOB, head_sha=sha, status="completed", conclusion="success")
        branch = {"protected": False, "commit": {"sha": sha}}
        responses = [branch, {"id": 123, "path": bridge.WORKFLOW_PATH},
                     {"workflow_runs": [{"id": 456}]}, candidate,
                     {"jobs": [job, job | {"name": "M5 local export only"}]}, branch]
        with tempfile.TemporaryDirectory() as root:
            state = Path(root)
            with patch.object(bridge, "api", side_effect=responses), patch.object(
                bridge, "status", side_effect=RuntimeError("status denied")
            ), patch.object(bridge.sp, "run") as run:
                with self.assertRaisesRegex(RuntimeError, "status denied"):
                    bridge.process(Path("."), sha, since, state, False)
                run.assert_not_called()
                self.assertFalse((state / "456.started").exists())

if __name__ == "__main__":
    unittest.main()
