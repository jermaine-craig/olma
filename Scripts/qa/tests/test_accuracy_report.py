"""Tests for accuracy_report.py glue — mapping transcripts to fixtures + metrics."""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import accuracy_report as ar  # noqa: E402


class BuildEntriesTests(unittest.TestCase):
    def setUp(self):
        self.fixtures = {
            "prose-01": {"bucket": "prose", "text": "hello there friend"},
            "numbers-01": {"bucket": "numbers", "text": "one two three"},
        }

    def test_maps_transcripts_to_fixtures_by_filename_stem(self):
        transcripts = [
            {"audio": "/tmp/accuracy/prose-01.wav", "text": "hello there friend"},
            {"audio": "/tmp/accuracy/numbers-01.wav", "text": "one two three"},
        ]
        entries = ar.build_entries(self.fixtures, transcripts)
        by_id = {e["id"]: e for e in entries}
        self.assertEqual(by_id["prose-01"]["reference"], "hello there friend")
        self.assertEqual(by_id["prose-01"]["hypothesis"], "hello there friend")
        self.assertEqual(by_id["numbers-01"]["bucket"], "numbers")

    def test_ignores_transcripts_with_no_matching_fixture(self):
        transcripts = [{"audio": "/tmp/accuracy/ghost-99.wav", "text": "x"}]
        entries = ar.build_entries(self.fixtures, transcripts)
        self.assertEqual(entries, [])


class MetricsTests(unittest.TestCase):
    def test_flat_metrics_have_overall_and_bucket_keys(self):
        import wer
        agg = wer.aggregate([
            {"id": "a", "bucket": "prose", "reference": "a b c", "hypothesis": "a b c"},
            {"id": "b", "bucket": "numbers", "reference": "one two", "hypothesis": "one three"},
        ])
        m = ar.to_metrics(agg)
        self.assertIn("overall.wer", m)
        self.assertIn("bucket.prose.wer", m)
        self.assertIn("bucket.numbers.wer", m)
        self.assertEqual(m["bucket.prose.wer"], 0.0)
        self.assertAlmostEqual(m["bucket.numbers.wer"], 0.5)


if __name__ == "__main__":
    unittest.main()
