import unittest
from unittest.mock import patch

import layout
import queue_metrics


class ScalingTest(unittest.TestCase):
    def test_each_layout_has_dedicated_private_paths(self):
        for count in layout.COUNTS:
            text = layout.render(count)
            for index in range(int(count)):
                suffix = f"-{index}" if index else ""
                self.assertEqual(text.count(f'R2P_BOX_ID: "{index}"'), 1)
                self.assertEqual(text.count(f"/boxes{suffix}:"), 1)
                self.assertEqual(text.count(f"/r2p-judge0-staging{suffix}\n"), 3)
                volume = "worker_state" + (f"_{index}" if index else "")
                self.assertEqual(text.count(volume + ":/run/r2p"), 1)

    def test_invalid_and_injected_counts_rejected(self):
        for count in ("", "-1", "0", "3", "5", "7", "1;echo", "2\n4"):
            with self.assertRaises(ValueError):
                layout.render(count)

    def test_metrics_include_retries_and_queue_tail(self):
        stats = queue_metrics.summary([{"ms": 3, "attempt": 2, "owner": "a"},
                                       {"ms": 1, "attempt": 1, "owner": "b"}])
        self.assertEqual(stats["workers_used"], 2)
        self.assertEqual(stats["retries"], 1)
        self.assertEqual(stats["mean_ms"], 2)
        self.assertEqual(stats["percentile_ms"]["95"], 3)

    def test_unexpected_replicas_block_benchmark(self):
        with patch.object(queue_metrics.Path, "read_text", return_value="2"), \
                patch.object(queue_metrics, "docker", side_effect=["a b", "worker", "worker"]):
            with self.assertRaisesRegex(RuntimeError, "replicas"):
                queue_metrics.inventory()

    def test_incomplete_evidence_rejected(self):
        db = queue_metrics.Database("local")
        point = dict.fromkeys(("commits", "rollbacks", "blocks_read", "buffer_hits", "temp_bytes",
                               "deadlocks", "active_seconds", "lock_waiters", "ungranted_locks"), 0)
        db.samples.append(point)
        run = {"samples": [{"request_ids": ["0" * 32]}]}
        with patch.object(db.thread, "join"), patch.object(db, "sql", side_effect=[point, None]):
            with self.assertRaisesRegex(RuntimeError, "Incomplete"):
                db.finish(run)

    def test_isolation_probe_detects_a_wrong_compilation(self):
        import base64
        import benchmark

        cases = [{"id": "one", "stdin": "7"}, {"id": "two", "stdin": "8"}]
        for substitute in (False, True):
            def fake_request(token, path, body=None):
                if body:
                    self.assertIn("O_EXCL", body["source_code"])
                    self.assertIn(body["request_id"], body["source_code"])
                    fake_request.owner = "other" if substitute else body["request_id"]
                    return 202, {"token": "job"}
                results = []
                for case in cases:
                    text = f'{fake_request.owner}:{int(case["stdin"])*2}'
                    results.append({"id": case["id"], "status": "executed",
                                    "stdout_base64": base64.b64encode(text.encode()).decode(),
                                    "cpu_time_seconds": 0.01, "memory_kb": 40})
                return 200, {"status": "completed", "completed_count": 2, "results": results,
                             "compilation": {"cpu_time_seconds": 1, "memory_kb": 20}}

            with patch.object(benchmark, "request", fake_request):
                if substitute:
                    with self.assertRaisesRegex(RuntimeError, "mismatch"):
                        benchmark.run_job("test", 54, cases, {}, "run", True)
                else:
                    benchmark.run_job("test", 54, cases, {}, "run", True)
