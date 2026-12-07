"""Tests for baseline_gate.py — regression gate shared by latency + accuracy."""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import baseline_gate as bg  # noqa: E402


class CompareTests(unittest.TestCase):
    def test_equal_is_ok(self):
        rep = bg.compare({"a": 100.0}, {"a": 100.0}, tolerance=0.15)
        self.assertEqual(rep[0]["status"], "ok")
        self.assertFalse(rep[0]["regressed"])

    def test_within_tolerance_is_ok(self):
        rep = bg.compare({"a": 110.0}, {"a": 100.0}, tolerance=0.15)
        self.assertFalse(rep[0]["regressed"])

    def test_beyond_tolerance_is_regression(self):
        rep = bg.compare({"a": 120.0}, {"a": 100.0}, tolerance=0.15)
        self.assertTrue(rep[0]["regressed"])
        self.assertEqual(rep[0]["status"], "regressed")

    def test_improvement_is_ok(self):
        rep = bg.compare({"a": 50.0}, {"a": 100.0}, tolerance=0.15)
        self.assertFalse(rep[0]["regressed"])

    def test_metric_missing_from_current_is_flagged_not_regressed(self):
        rep = bg.compare({}, {"a": 100.0}, tolerance=0.15)
        self.assertEqual(rep[0]["status"], "missing")
        self.assertFalse(rep[0]["regressed"])

    def test_new_metric_not_in_baseline_is_flagged_not_regressed(self):
        rep = bg.compare({"b": 5.0}, {"a": 100.0}, tolerance=0.15)
        statuses = {r["metric"]: r["status"] for r in rep}
        self.assertEqual(statuses["b"], "new")
        self.assertFalse([r for r in rep if r["metric"] == "b"][0]["regressed"])

    def test_abs_floor_suppresses_tiny_changes(self):
        # WER baseline 0.0, current 0.01, floor 0.02 → noise, not a regression.
        rep = bg.compare({"w": 0.01}, {"w": 0.0}, tolerance=0.15, abs_floor=0.02)
        self.assertFalse(rep[0]["regressed"])

    def test_abs_floor_still_catches_real_regression(self):
        rep = bg.compare({"w": 0.05}, {"w": 0.0}, tolerance=0.15, abs_floor=0.02)
        self.assertTrue(rep[0]["regressed"])


class GateTests(unittest.TestCase):
    def test_gate_ok_when_no_regressions(self):
        ok, rep = bg.gate({"a": 100.0, "b": 5.0}, {"a": 100.0, "b": 5.0}, tolerance=0.15)
        self.assertTrue(ok)

    def test_gate_fails_on_any_regression(self):
        ok, rep = bg.gate({"a": 200.0, "b": 5.0}, {"a": 100.0, "b": 5.0}, tolerance=0.15)
        self.assertFalse(ok)

    def test_gate_ok_when_only_missing_or_new(self):
        ok, rep = bg.gate({"c": 1.0}, {"a": 100.0}, tolerance=0.15)
        self.assertTrue(ok)


if __name__ == "__main__":
    unittest.main()
