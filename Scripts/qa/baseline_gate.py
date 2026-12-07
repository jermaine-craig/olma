"""Regression gate shared by the latency and accuracy evals.

Compares a current run's metrics (a flat {name: value} dict) against a committed
baseline of the same shape. Every metric here is "higher is worse" (latency ms,
WER), so a metric regresses when it exceeds its baseline by more than a relative
tolerance AND by more than an absolute floor (the floor stops a near-zero
baseline — e.g. WER 0.0 on clean synthetic audio — from tripping on noise).
"""
from __future__ import annotations


def compare(current: dict, baseline: dict, *, tolerance: float = 0.15, abs_floor: float = 0.0) -> list[dict]:
    """Per-metric comparison report. Statuses: ok / regressed / missing / new.

    - missing: in baseline, absent from current (can't judge → not a regression).
    - new:     in current, absent from baseline (nothing to compare → not a regression).
    """
    report = []
    for name in sorted(set(baseline) | set(current)):
        base = baseline.get(name)
        cur = current.get(name)
        if base is None:
            report.append({"metric": name, "baseline": None, "current": cur,
                           "delta_pct": None, "regressed": False, "status": "new"})
            continue
        if cur is None:
            report.append({"metric": name, "baseline": base, "current": None,
                           "delta_pct": None, "regressed": False, "status": "missing"})
            continue
        delta = cur - base
        delta_pct = (delta / base * 100.0) if base else float("inf")
        regressed = (cur > base * (1.0 + tolerance)) and (delta > abs_floor)
        report.append({"metric": name, "baseline": base, "current": cur,
                       "delta_pct": delta_pct, "regressed": regressed,
                       "status": "regressed" if regressed else "ok"})
    return report


def gate(current: dict, baseline: dict, *, tolerance: float = 0.15, abs_floor: float = 0.0) -> tuple[bool, list[dict]]:
    """Return (ok, report). ok is False if any metric regressed."""
    report = compare(current, baseline, tolerance=tolerance, abs_floor=abs_floor)
    ok = not any(r["regressed"] for r in report)
    return ok, report


def format_report(report: list[dict], *, unit: str = "") -> str:
    """Human-readable table for stdout / summary files."""
    rows = ["{:<40}{:>12}{:>12}{:>10}  {}".format("metric", "baseline", "current", "delta%", "status")]
    rows.append("-" * 86)
    for r in report:
        base = "-" if r["baseline"] is None else f"{r['baseline']:.3f}{unit}"
        cur = "-" if r["current"] is None else f"{r['current']:.3f}{unit}"
        dp = "-" if r["delta_pct"] is None else f"{r['delta_pct']:+.1f}%"
        flag = "✗ REGRESSED" if r["regressed"] else ("· " + r["status"])
        rows.append("{:<40}{:>12}{:>12}{:>10}  {}".format(r["metric"], base, cur, dp, flag))
    return "\n".join(rows)
