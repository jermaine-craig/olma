"""Tests for gap_sweep.py — issue formatting + new-finding selection."""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import gap_sweep as gs  # noqa: E402
import issue_ledger as il  # noqa: E402


class IssueFormatTests(unittest.TestCase):
    def setUp(self):
        self.finding = {
            "title": "Stuck recording after wake",
            "file": "Olma/ViewModels/DictationViewModel.swift",
            "line": 432,
            "severity": "P2",
            "detail": "After display sleep the recorder never resets.",
        }

    def test_title_is_prefixed_and_includes_finding_title(self):
        t = gs.issue_title(self.finding)
        self.assertIn("Stuck recording after wake", t)
        self.assertTrue(t.startswith("[gap-sweep]"))

    def test_body_includes_location_severity_and_detail(self):
        b = gs.issue_body(self.finding)
        self.assertIn("DictationViewModel.swift", b)
        self.assertIn("432", b)
        self.assertIn("P2", b)
        self.assertIn("never resets", b)

    def test_body_embeds_stable_dedup_marker(self):
        b = gs.issue_body(self.finding)
        self.assertIn(il.finding_key(self.finding), b)
        self.assertIn(gs.MARKER_PREFIX, b)


class MarkerTests(unittest.TestCase):
    def test_extracts_keys_from_issue_bodies(self):
        bodies = [
            "Some text\n<!-- olma-gap-sweep:214110f0285ca2c7 -->\n",
            "no marker here",
            "<!-- olma-gap-sweep:aa0021980b37ae7b -->",
        ]
        keys = gs.extract_marker_keys(bodies)
        self.assertEqual(keys, {"214110f0285ca2c7", "aa0021980b37ae7b"})

    def test_seeding_marks_those_findings_as_seen(self):
        # A finding whose key is already on a GitHub issue must be deduped out.
        f = {"title": "bug A", "file": "a.swift"}
        key = il.finding_key(f)
        ledger = {"findings": {}}
        gs.seed_keys(ledger, {key})
        new = gs.select_new([f], ledger)
        self.assertEqual(new, [])


class SelectNewTests(unittest.TestCase):
    def test_only_unseen_findings_are_selected(self):
        ledger = {"findings": {}}
        f1 = {"title": "bug one", "file": "a.swift"}
        f2 = {"title": "bug two", "file": "b.swift"}
        il.record(ledger, [f1], run_id="r0")  # f1 already seen
        new = gs.select_new([f1, f2], ledger)
        self.assertEqual([f["title"] for f in new], ["bug two"])


if __name__ == "__main__":
    unittest.main()
