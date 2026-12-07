#!/usr/bin/env python3
"""Driver for the scheduled adversarial gap-sweep.

The multi-agent find→verify fan-out lives in `gap-sweep.workflow.js` (run via the
Workflow tool). That workflow can't touch the filesystem or `gh`, so this script
is the deterministic second half: take the workflow's verified findings, dedup
them against the persistent ledger (issue_ledger.py), and either propose or open
GitHub issues for the NEW ones only.

  # dry run (default): write proposed issue markdown, update the ledger, open nothing
  python3 Scripts/qa/gap_sweep.py --findings findings.json --run-id 2026-06-22

  # actually file issues (explicit opt-in; needs `gh` auth)
  python3 Scripts/qa/gap_sweep.py --findings findings.json --run-id 2026-06-22 --open-issues

Findings JSON: a list of {title, file, line?, severity?, detail?}.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import issue_ledger as il  # noqa: E402

MARKER_PREFIX = "olma-gap-sweep"
_MARKER_RE = re.compile(rf"{MARKER_PREFIX}:([0-9a-f]+)")
ISSUE_LABEL = "nightly-audit"
DEFAULT_LEDGER = "output/issue-ledger.json"


def issue_title(finding: dict) -> str:
    return f"[gap-sweep] {finding.get('title', 'untitled finding')}"


def issue_body(finding: dict) -> str:
    """Markdown body with a stable dedup marker so a future run (or a human) can
    match this issue back to the finding even outside the ledger."""
    loc = finding.get("file", "?")
    if finding.get("line"):
        loc += f":{finding['line']}"
    key = il.finding_key(finding)
    return (
        f"**Severity:** {finding.get('severity', 'unspecified')}\n"
        f"**Location:** `{loc}`\n\n"
        f"{finding.get('detail', '(no detail provided)')}\n\n"
        f"---\n"
        f"_Filed by the scheduled gap-sweep. Verified by adversarial review before filing._\n"
        f"<!-- {MARKER_PREFIX}:{key} -->\n"
    )


def select_new(findings: list[dict], ledger: dict) -> list[dict]:
    new, _seen = il.partition(findings, ledger)
    return new


def extract_marker_keys(bodies: list[str]) -> set:
    """Pull the embedded dedup keys out of existing issue bodies."""
    keys = set()
    for b in bodies:
        keys.update(_MARKER_RE.findall(b or ""))
    return keys


def seed_keys(ledger: dict, keys: set) -> None:
    """Mark these finding-keys as already seen (without per-finding metadata)."""
    store = ledger.setdefault("findings", {})
    for k in keys:
        store.setdefault(k, {"title": "(from GitHub issue)", "file": "",
                             "first_seen": "github", "last_seen": "github"})


def seed_from_github(ledger: dict) -> int:
    """Reconstruct the seen-set from existing gap-sweep issues so a scheduled run
    on a fresh checkout still dedups. Returns the number of keys seeded."""
    out = subprocess.run(
        ["gh", "issue", "list", "--state", "all", "--label", ISSUE_LABEL,
         "--limit", "1000", "--json", "body"],
        check=True, capture_output=True, text=True,
    )
    bodies = [it.get("body", "") for it in json.loads(out.stdout or "[]")]
    keys = extract_marker_keys(bodies)
    seed_keys(ledger, keys)
    return len(keys)


def _open_issue(finding: dict) -> str:
    out = subprocess.run(
        ["gh", "issue", "create", "--title", issue_title(finding),
         "--body", issue_body(finding), "--label", ISSUE_LABEL],
        check=True, capture_output=True, text=True,
    )
    return out.stdout.strip()


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--findings", required=True, help="JSON list of verified findings")
    ap.add_argument("--run-id", required=True, help="stable id for this sweep (e.g. the date)")
    ap.add_argument("--ledger", default=DEFAULT_LEDGER)
    ap.add_argument("--open-issues", action="store_true", help="actually file GitHub issues (needs gh)")
    ap.add_argument("--seed-from-gh", action="store_true",
                    help="reconstruct the seen-set from existing GitHub issues first "
                         "(use for scheduled runs on a fresh checkout)")
    args = ap.parse_args(argv)

    findings = json.load(open(args.findings))
    ledger = il.load(args.ledger)
    if args.seed_from_gh:
        seeded = seed_from_github(ledger)
        print(f"Seeded {seeded} known finding-key(s) from existing GitHub issues.")
    new = select_new(findings, ledger)

    outdir = os.path.join("output", f"{args.run_id}-gap-sweep", "proposed")
    os.makedirs(outdir, exist_ok=True)

    print(f"{len(findings)} verified findings; {len(new)} new (not in ledger).")
    for f in new:
        path = os.path.join(outdir, f"{il.finding_key(f)}.md")
        open(path, "w").write(f"# {issue_title(f)}\n\n{issue_body(f)}")
        if args.open_issues:
            url = _open_issue(f)
            print(f"  filed: {url}")
        else:
            print(f"  proposed: {path}")

    # Record ALL findings: new ones get added, recurring ones get last_seen
    # bumped (a finding seen across many sweeps but never fixed is escalatable).
    il.record(ledger, findings, run_id=args.run_id)
    il.save(args.ledger, ledger)
    print(f"Ledger updated → {args.ledger} ({len(ledger['findings'])} known findings).")
    if not args.open_issues and new:
        print("Dry run — review the proposed/ markdown, then re-run with --open-issues to file.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
