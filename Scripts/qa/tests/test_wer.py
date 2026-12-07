"""Tests for wer.py — normalisation + word-error-rate + aggregation."""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import wer  # noqa: E402


class NormaliseTests(unittest.TestCase):
    def test_lowercases_and_strips_punctuation(self):
        self.assertEqual(wer.normalise("Hello, World."), ["hello", "world"])

    def test_collapses_whitespace(self):
        self.assertEqual(wer.normalise("  the   quick \n fox "), ["the", "quick", "fox"])

    def test_keeps_intra_word_apostrophes(self):
        self.assertEqual(wer.normalise("don't can't"), ["don't", "can't"])

    def test_empty_string_is_no_tokens(self):
        self.assertEqual(wer.normalise(""), [])


class WerTests(unittest.TestCase):
    def test_identical_is_zero(self):
        r = wer.score("the cat sat", "the cat sat")
        self.assertEqual(r["wer"], 0.0)
        self.assertEqual(r["ref_words"], 3)

    def test_single_substitution(self):
        r = wer.score("the cat sat", "the dog sat")
        self.assertEqual(r["sub"], 1)
        self.assertEqual(r["del"], 0)
        self.assertEqual(r["ins"], 0)
        self.assertAlmostEqual(r["wer"], 1 / 3)

    def test_single_deletion(self):
        r = wer.score("the cat sat", "the sat")
        self.assertEqual(r["del"], 1)
        self.assertAlmostEqual(r["wer"], 1 / 3)

    def test_single_insertion(self):
        r = wer.score("the cat sat", "the cat sat down")
        self.assertEqual(r["ins"], 1)
        self.assertAlmostEqual(r["wer"], 1 / 3)

    def test_punctuation_and_case_ignored(self):
        r = wer.score("Hello, world.", "hello world")
        self.assertEqual(r["wer"], 0.0)

    def test_empty_hypothesis_is_all_deletions(self):
        r = wer.score("a b c", "")
        self.assertEqual(r["del"], 3)
        self.assertEqual(r["wer"], 1.0)

    def test_empty_reference_is_safe(self):
        r = wer.score("", "")
        self.assertEqual(r["wer"], 0.0)
        self.assertEqual(r["ref_words"], 0)


class AggregateTests(unittest.TestCase):
    def test_overall_is_micro_averaged(self):
        # 1 error over 3 words + 0 errors over 3 words = 1/6 overall,
        # NOT the macro mean of (1/3, 0) = 1/6 here but differs in general.
        entries = [
            {"bucket": "prose", "reference": "the cat sat", "hypothesis": "the dog sat"},
            {"bucket": "prose", "reference": "one two three", "hypothesis": "one two three"},
        ]
        agg = wer.aggregate(entries)
        self.assertAlmostEqual(agg["overall"]["wer"], 1 / 6)
        self.assertEqual(agg["overall"]["ref_words"], 6)

    def test_per_bucket_breakdown(self):
        entries = [
            {"bucket": "numbers", "reference": "ten", "hypothesis": "then"},
            {"bucket": "prose", "reference": "hi there", "hypothesis": "hi there"},
        ]
        agg = wer.aggregate(entries)
        self.assertAlmostEqual(agg["buckets"]["numbers"]["wer"], 1.0)
        self.assertEqual(agg["buckets"]["prose"]["wer"], 0.0)

    def test_aggregate_carries_per_entry_scores(self):
        entries = [{"id": "x1", "bucket": "prose", "reference": "a b", "hypothesis": "a c"}]
        agg = wer.aggregate(entries)
        self.assertEqual(agg["entries"][0]["id"], "x1")
        self.assertAlmostEqual(agg["entries"][0]["wer"], 0.5)


if __name__ == "__main__":
    unittest.main()
