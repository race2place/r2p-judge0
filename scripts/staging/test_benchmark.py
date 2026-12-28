import base64
import unittest
from unittest.mock import patch

import benchmark


class BenchmarkTest(unittest.TestCase):
    def test_comparison_checks_each_output_and_admission_count(self):
        payloads = {}

        def fake_request(token, path, payload=None):
            if payload:
                job = payload["request_id"]
                payloads[job] = payload
                return 202, {"token": job}
            cases = payloads[path[1:]]["test_cases"]
            rows = [{"id": case["id"], "status": "executed", "cpu_time_seconds": 0.1,
                     "memory_kb": 70, "stdout_base64": base64.b64encode(str(int(case["stdin"]) * 2).encode()).decode()}
                    for case in cases]
            return 200, {"status": "completed", "completed_count": len(rows),
                         "compilation": {"cpu_time_seconds": 1, "memory_kb": 80}, "results": rows}

        with patch.object(benchmark, "request", fake_request):
            individual = benchmark.measure("private", 54, 7, {}, True, 0)
            suite = benchmark.measure("private", 54, 7, {}, False, 0)
        self.assertEqual(individual["jobs"], 7)
        self.assertEqual(suite["jobs"], 1)
        self.assertEqual(len(payloads), 8)
        self.assertAlmostEqual(suite["execution_cpu"], individual["execution_cpu"])

    def test_malformed_results_fail_validation(self):
        with patch.object(benchmark, "request", side_effect=[
                (202, {"token": "example"}),
                (200, {"status": "completed", "completed_count": 1, "results": []})]):
            with self.assertRaises(RuntimeError):
                benchmark.measure("private", 54, 1, {}, False, 0)


if __name__ == "__main__":
    unittest.main()
