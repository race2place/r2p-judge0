"""Exercise deployment gates without opening a network connection."""
import unittest
from unittest.mock import patch
from pathlib import Path

import benchmark


class StagingGuards(unittest.TestCase):
    def test_emulated_cpu_rejected_before_admission(self):
        with patch.object(Path, "read_text", return_value="QEMU Virtual CPU"), patch.object(benchmark, "request") as req:
            with self.assertRaisesRegex(SystemExit, "emulation"):
                benchmark.configuration()
            req.assert_not_called()

    def test_v2_host_rejected_before_reading_the_client_token(self):
        def read_text(path):
            if str(path) == "/proc/cpuinfo":
                return "native"
            raise AssertionError("unexpected credential or identity lookup")

        with patch.object(Path, "read_text", read_text), patch.object(Path, "is_file", return_value=False), \
                patch.object(Path, "exists", return_value=True), patch.object(benchmark, "request") as req:
            with self.assertRaisesRegex(SystemExit, "cgroup v1"):
                benchmark.configuration()
            req.assert_not_called()

    def test_staging_identity_must_match_before_load(self):
        with patch.object(benchmark, "configuration", return_value={
            "R2P_SERVICE_TOKEN": "x" * 64, "R2P_STAGE_ID": "a" * 32
        }), patch.object(benchmark, "request", return_value=(200, {"stage_id": "different"})) as req, \
                patch("sys.argv", ["benchmark.py", "--language", "54", "--cases", "1"]):
            with self.assertRaisesRegex(SystemExit, "identity"):
                benchmark.main()
            req.assert_called_once_with("x" * 64, "/capabilities")


if __name__ == "__main__":
    unittest.main()
