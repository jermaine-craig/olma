#!/usr/bin/env python3
"""Score transcription-accuracy: map collected transcripts to golden fixtures,
compute per-bucket + overall WER, write a report + flat metrics, and optionally
gate against / update a committed baseline.

Driven by accuracy-eval.sh, but importable + testable in isolation: the scoring
lives in wer.py and the gate in baseline_gate.py.

  python3 accuracy_report.py \
      --fixtures Scripts/qa/fixtures/accuracy/manifest.json \
      --transcripts _temp/accuracy/transcripts.jsonl \
      --outdir output/2026-06-22-accuracy \
      [--gate --baseline Scripts/qa/accuracy-baseline.json] \
      [--update-baseline Scripts/qa/accuracy-baseline.json] \
      [--tolerance 0.15] [--abs-floor 0.02]
"""
from __future__ import annotations

import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import baseline_gate as bg  # noqa: E402
import wer  # noqa: E402


def load_fixtures(path: str) -> dict:
    """Return {id: {bucket, text}} from the golden-set manifest."""
    with open(path) as f:
        data = json.load(f)
    return {e["id"]: {"bucket": e.get("bucket", "default"), "text": e["text"]}
            for e in data["entries"]}


def read_transcripts(path: str) -> list[dict]:
    """Read the JSONL of {audio, text} lines the harness collected from the app."""
    out = []
    with open(path) as f:
        for ln in f:
            ln = ln.strip()
            if ln:
                out.append(json.loads(ln))
    return out


def build_entries(fixtures: dict, transcripts: list[dict]) -> list[dict]:
    """Join transcripts to fixtures by filename stem (the wav is named <id>.wav).

    Transcripts whose stem has no matching fixture are dropped (logged by caller).
    """
    entries = []
    for t in transcripts:
        stem = os.path.splitext(os.path.basename(t.get("audio", "")))[0]
        fx = fixtures.get(stem)
        if not fx:
            continue
        entries.append({
            "id": stem,
            "bucket": fx["bucket"],
            "reference": fx["text"],
            "hypothesis": t.get("text", ""),
        })
    return entries


def to_metrics(agg: dict) -> dict:
    """Flatten an aggregate into gate-friendly {metric: value} keys."""
    metrics = {"overall.wer": agg["overall"]["wer"]}
    for name, b in agg["buckets"].items():
        metrics[f"bucket.{name}.wer"] = b["wer"]
    return metrics


def format_summary(agg: dict) -> str:
    lines = ["Transcription accuracy (WER) — lower is better", ""]
    lines.append(f"{'bucket':<16}{'n':>4}{'errors':>9}{'words':>9}{'WER':>9}")
    lines.append("-" * 47)
    for name in sorted(agg["buckets"]):
        b = agg["buckets"][name]
        lines.append(f"{name:<16}{b['n']:>4}{b['errors']:>9}{b['ref_words']:>9}{b['wer'] * 100:>8.2f}%")
    o = agg["overall"]
    lines.append("-" * 47)
    lines.append(f"{'OVERALL':<16}{o['n']:>4}{o['errors']:>9}{o['ref_words']:>9}{o['wer'] * 100:>8.2f}%")
    worst = sorted(agg["entries"], key=lambda e: e["wer"], reverse=True)[:5]
    if worst and worst[0]["wer"] > 0:
        lines += ["", "Worst entries:"]
        for e in worst:
            if e["wer"] > 0:
                lines.append(f"  {e['id']:<14} WER {e['wer'] * 100:5.1f}%  ({e['sub']}S {e['del']}D {e['ins']}I / {e['ref_words']}w)")
    return "\n".join(lines)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--fixtures", required=True)
    ap.add_argument("--transcripts", required=True)
    ap.add_argument("--outdir", required=True)
    ap.add_argument("--gate", action="store_true")
    ap.add_argument("--baseline")
    ap.add_argument("--update-baseline")
    ap.add_argument("--tolerance", type=float, default=0.15)
    ap.add_argument("--abs-floor", type=float, default=0.02)
    args = ap.parse_args(argv)

    fixtures = load_fixtures(args.fixtures)
    transcripts = read_transcripts(args.transcripts)
    entries = build_entries(fixtures, transcripts)

    matched = {e["id"] for e in entries}
    missing = [fid for fid in fixtures if fid not in matched]
    if missing:
        sys.stderr.write(f"warning: {len(missing)} fixture(s) had no transcript: {', '.join(missing)}\n")

    if not entries:
        sys.stderr.write("error: no transcripts matched any fixture — nothing to score\n")
        return 2

    agg = wer.aggregate(entries)
    metrics = to_metrics(agg)

    os.makedirs(args.outdir, exist_ok=True)
    summary = format_summary(agg)
    print("\n" + summary + "\n")
    open(os.path.join(args.outdir, "summary.txt"), "w").write(summary + "\n")
    json.dump({"metrics": metrics, "aggregate": agg},
              open(os.path.join(args.outdir, "metrics.json"), "w"), indent=2)

    if args.update_baseline:
        json.dump(metrics, open(args.update_baseline, "w"), indent=2, sort_keys=True)
        print(f"Wrote baseline → {args.update_baseline}")

    if args.gate:
        if not args.baseline or not os.path.exists(args.baseline):
            sys.stderr.write(f"error: --gate needs an existing --baseline (got {args.baseline}); "
                             f"run with --update-baseline first\n")
            return 2
        baseline = json.load(open(args.baseline))
        ok, report = bg.gate(metrics, baseline, tolerance=args.tolerance, abs_floor=args.abs_floor)
        print("\n" + bg.format_report(report) + "\n")
        if not ok:
            sys.stderr.write("✗ ACCURACY REGRESSION — WER exceeded baseline tolerance.\n")
            return 1
        print("✓ accuracy within baseline tolerance")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
