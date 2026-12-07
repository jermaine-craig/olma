"""Tests for issue_ledger.py — stable dedup of audit findings across runs."""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import issue_ledger as il  # noqa: E402


class KeyTests(unittest.TestCase):
    def test_key_is_stable_across_whitespace_and_case(self):
        a = il.finding_key({"file": "Olma/Foo.swift", "title": "Stuck recording  state"})
        b = il.finding_key({"file": "Olma/Foo.swift", "title": "stuck recording state"})
        self.assertEqual(a, b)

    def test_key_differs_by_file(self):
        a = il.finding_key({"file": "Olma/Foo.swift", "title": "Stuck recording"})
        b = il.finding_key({"file": "Olma/Bar.swift", "title": "Stuck recording"})
        self.assertNotEqual(a, b)

    def test_key_ignores_trailing_punctuation(self):
        a = il.finding_key({"file": "x.swift", "title": "Crash on wake."})
        b = il.finding_key({"file": "x.swift", "title": "Crash on wake"})
        self.assertEqual(a, b)


class PartitionTests(unittest.TestCase):
    def test_unseen_findings_are_new(self):
        ledger = {"findings": {}}
        findings = [{"file": "a.swift", "title": "bug one"}]
        new, seen = il.partition(findings, ledger)
        self.assertEqual(len(new), 1)
        self.assertEqual(len(seen), 0)

    def test_recorded_findings_are_seen(self):
        ledger = {"findings": {}}
        findings = [{"file": "a.swift", "title": "bug one"}]
        il.record(ledger, findings, run_id="r1")
        new, seen = il.partition(findings, ledger)
        self.assertEqual(len(new), 0)
        self.assertEqual(len(seen), 1)


class RecordTests(unittest.TestCase):
    def test_record_adds_new_keys(self):
        ledger = {"findings": {}}
        added = il.record(ledger, [{"file": "a.swift", "title": "bug one"}], run_id="r1")
        self.assertEqual(added, 1)
        self.assertEqual(len(ledger["findings"]), 1)

    def test_record_is_idempotent_but_updates_last_seen(self):
        ledger = {"findings": {}}
        f = [{"file": "a.swift", "title": "bug one"}]
        il.record(ledger, f, run_id="r1")
        added = il.record(ledger, f, run_id="r2")
        self.assertEqual(added, 0)
        self.assertEqual(len(ledger["findings"]), 1)
        key = il.finding_key(f[0])
        self.assertEqual(ledger["findings"][key]["first_seen"], "r1")
        self.assertEqual(ledger["findings"][key]["last_seen"], "r2")


class RoundTripTests(unittest.TestCase):
    def test_load_missing_returns_empty_ledger(self):
        ledger = il.load(os.path.join(tempfile.gettempdir(), "does-not-exist-xyz.json"))
        self.assertEqual(ledger, {"findings": {}})

    def test_save_then_load(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "ledger.json")
            ledger = {"findings": {}}
            il.record(ledger, [{"file": "a.swift", "title": "bug"}], run_id="r1")
            il.save(path, ledger)
            again = il.load(path)
            self.assertEqual(len(again["findings"]), 1)


if __name__ == "__main__":
    unittest.main()
