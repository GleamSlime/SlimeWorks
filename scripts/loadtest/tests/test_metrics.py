#!/usr/bin/env python3
"""压测脚本指标/响应判定回归测试。"""

from __future__ import annotations

from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import loadtest_node  # noqa: E402


class MetricsTests(unittest.TestCase):
    def test_percentile_nearest_rank(self) -> None:
        values = [float(i) for i in range(1, 101)]
        self.assertEqual(loadtest_node.percentile(values, 50), 50.0)
        self.assertEqual(loadtest_node.percentile(values, 95), 95.0)
        self.assertEqual(loadtest_node.percentile(values, 99), 99.0)
        self.assertEqual(loadtest_node.percentile([3.5], 99), 3.5)
        self.assertEqual(loadtest_node.percentile([], 95), 0.0)

    def test_response_ok_requires_status_and_success_prefix(self) -> None:
        self.assertTrue(
            loadtest_node.response_ok(200, b'{"success":true,"data":[]}', "json")
        )
        self.assertFalse(
            loadtest_node.response_ok(200, b'{"success":false,"error":"x"}', "json")
        )
        self.assertFalse(
            loadtest_node.response_ok(500, b'{"success":true,"data":[]}', "json")
        )
        self.assertTrue(
            loadtest_node.response_ok(
                200, b'{"data":{"name":"x"},"success":true}', "json"
            )
        )
        self.assertTrue(loadtest_node.response_ok(200, b"PNGDATA", "binary"))
        self.assertFalse(loadtest_node.response_ok(200, b"", "binary"))

    def test_comparison_builds_ratio_and_handles_zero_baseline(self) -> None:
        baseline = {
            "results": [
                {
                    "endpoint": "novel_list",
                    "concurrency": 1,
                    "rps": 2.0,
                    "p95_ms": 500.0,
                    "error_rate": 0.0,
                    "avg_response_bytes": 40000000.0,
                }
            ]
        }
        current = [
            {
                "endpoint": "novel_list",
                "concurrency": 1,
                "rps": 20.0,
                "p95_ms": 5.0,
                "error_rate": 0.0,
                "avg_response_bytes": 40000.0,
            }
        ]
        comparison = loadtest_node.build_comparison(current, baseline)
        self.assertEqual(len(comparison), 1)
        self.assertEqual(comparison[0]["rps_ratio"], 10.0)
        self.assertEqual(comparison[0]["current_p95_ms"], 5.0)

        baseline["results"][0]["rps"] = 0.0
        comparison = loadtest_node.build_comparison(current, baseline)
        self.assertIsNone(comparison[0]["rps_ratio"])


if __name__ == "__main__":
    unittest.main()
