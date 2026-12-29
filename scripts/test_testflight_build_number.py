import datetime as dt
import importlib.util
import os
import subprocess
from pathlib import Path
import tempfile
import sys
import unittest
from concurrent.futures import ProcessPoolExecutor

spec = importlib.util.spec_from_file_location(
    "number", Path(__file__).with_name("testflight-build-number.py")
)
sys.dont_write_bytecode = True
number = importlib.util.module_from_spec(spec)
spec.loader.exec_module(number)


def issue(path):
    return number.allocate(path, dt.datetime(2026, 12, 17, 3, 22, tzinfo=dt.timezone.utc))


class TestBuildNumber(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.path = Path(temp.name) / "strix/build"

    def test_same_time_and_clock_rollback(self):
        self.assertEqual(issue(self.path), "202612171222.1")
        self.assertEqual(issue(self.path), "202612171222.2")
        earlier = dt.datetime(2026, 12, 15, tzinfo=dt.timezone.utc)
        self.assertEqual(number.allocate(self.path, earlier), "202612171222.3")

    def test_separate_hosted_runs_use_jst_above_already_uploaded_floor(self):
        first = dt.datetime(2026, 12, 17, 4, 1, 4, tzinfo=dt.timezone.utc)
        later = dt.datetime(2026, 12, 17, 4, 1, 8, tzinfo=dt.timezone.utc)
        self.assertEqual(number.allocate(self.path, first), "202612171301.5")
        self.assertEqual(number.allocate(self.path.with_name("other-run"), later), "202612171301.9")

    def test_floor_and_carry(self):
        now = dt.datetime(2026, 12, 17, tzinfo=dt.timezone.utc)
        self.assertEqual(number.allocate(self.path, now, floor="202701010012.99"), "202701010013.1")
        with self.assertRaises(ValueError):
            number.allocate(self.path, now, requested="202612171222")

    def test_higher_explicit_build_records_state(self):
        now = dt.datetime(2026, 12, 17, tzinfo=dt.timezone.utc)
        self.assertEqual(number.allocate(self.path, now, requested="202701010021"), "202701010021")
        self.assertEqual(number.allocate(self.path, now), "202701010021.1")

    def test_parallel_local_allocations_are_distinct(self):
        with ProcessPoolExecutor(max_workers=4) as pool:
            allocated = list(pool.map(issue, [self.path] * 8))
        self.assertEqual(len(set(allocated)), 8)
        self.assertEqual(max(map(number.parse, allocated)), (202612171222, 8))

    def test_upload_preparation_passes_floor_to_shared_workflow(self):
        scratch = self.path.parents[1]
        subprocess.run(
            ["bash", ".github/testflight/prepare.sh"], cwd=Path(__file__).resolve().parents[1],
            env=dict(os.environ, UPLOAD="true", BUILD_NUMBER="", TESTFLIGHT_TEMP=str(scratch),
                     TESTFLIGHT_BUILD_FLOOR="299901010000.99", XDG_STATE_HOME=str(scratch / "state")),
            check=True,
        )
        self.assertEqual((scratch / "build-number").read_text().strip(), "299901010001.1")

    def test_bad_floor_rejected(self):
        now = dt.datetime(2026, 12, 17, tzinfo=dt.timezone.utc)
        with self.assertRaises(ValueError):
            number.allocate(self.path, now, floor="bad")


if __name__ == "__main__":
    unittest.main()
