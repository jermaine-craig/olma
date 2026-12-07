#!/usr/bin/env python3
"""Flag open GitHub issues whose fix has likely already landed.

The nightly/gap-sweep auditors *open* issues but never *close* them, and humans
forget to. So the tracker accumulates issues that are already fixed — the exact
trap hit on 2026-06-23, where #25 (shipped in commit caedd75) and #26 (fixed in
the working tree) were both still open.

This script reads every open issue, pulls the file paths it cites, and checks
whether those files changed *after* the issue was filed — either via a commit or
an uncommitted working-tree edit. Files that moved since the issue was filed are
a strong hint the issue is addressed and just needs closing.

It is deliberately conservative: it says "LIKELY FIXED — review", never "fixed".
It makes no changes; it prints a triage table plus ready-to-paste `gh issue close`
commands so you stay in control.

Usage:
    python3 Scripts/qa/verify_audit_issues.py                 # all open issues
    python3 Scripts/qa/verify_audit_issues.py --label nightly-audit
    python3 Scripts/qa/verify_audit_issues.py --json          # machine-readable

Requires: `gh` (authenticated) and a git checkout.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys

# Matches path-like tokens ending in a known source extension, optional :line.
FILE_RE = re.compile(
    r"(?<![\w/])"
    r"([\w][\w./-]*\.(?:swift|sh|py|js|ts|tsx|json|plist|entitlements|md|ya?ml|xml|h|m|mm|rs))"
    r"(?::(\d+))?"
)


def run(cmd: list[str]) -> str:
    """Run a command, returning stdout (stripped). Empty string on failure."""
    try:
        out = subprocess.run(cmd, capture_output=True, text=True, check=False)
        return out.stdout.strip()
    except FileNotFoundError:
        return ""


def open_issues(label: str | None) -> list[dict]:
    cmd = [
        "gh", "issue", "list", "--state", "open", "--limit", "300",
        "--json", "number,title,body,createdAt,labels,url",
    ]
    if label:
        cmd += ["--label", label]
    raw = run(cmd)
    if not raw:
        return []
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        return []


def cited_files(body: str) -> list[str]:
    """Unique, tracked-or-present file paths mentioned in the issue body."""
    seen: dict[str, None] = {}
    for m in FILE_RE.finditer(body or ""):
        path = m.group(1).lstrip("./")
        if path not in seen:
            seen[path] = None
    # Keep only paths that exist on disk or are tracked by git (handles deletes).
    out = []
    for p in seen:
        tracked = subprocess.run(
            ["git", "ls-files", "--error-unmatch", p],
            capture_output=True, text=True,
        ).returncode == 0
        if os.path.exists(p) or tracked:
            out.append(p)
    return out


def commits_since(path: str, since_iso: str) -> list[str]:
    """One-line commits touching `path` strictly after `since_iso`."""
    log = run([
        "git", "log", f"--since={since_iso}", "--date=short",
        "--pretty=%h %ad %s", "--", path,
    ])
    return [l for l in log.splitlines() if l.strip()]


def working_tree_dirty(path: str) -> bool:
    """True if `path` has uncommitted (staged/unstaged/untracked) changes."""
    status = run(["git", "status", "--porcelain", "--", path])
    return bool(status.strip())


def assess(issue: dict) -> dict:
    body = issue.get("body") or ""
    created = issue.get("createdAt", "")
    files = cited_files(body)

    evidence: list[str] = []
    changed = False
    for f in files:
        cs = commits_since(f, created) if created else []
        if cs:
            changed = True
            for c in cs:
                evidence.append(f"{f}: {c}")
        if working_tree_dirty(f):
            changed = True
            evidence.append(f"{f}: uncommitted working-tree changes")

    if not files:
        verdict = "MANUAL"
        note = "no file paths parsed from issue body"
    elif changed:
        verdict = "LIKELY FIXED"
        note = "cited files changed since the issue was filed"
    else:
        verdict = "STILL LIVE"
        note = "cited files unchanged since the issue was filed"

    return {
        "number": issue.get("number"),
        "title": issue.get("title", ""),
        "url": issue.get("url", ""),
        "verdict": verdict,
        "note": note,
        "files": files,
        "evidence": evidence,
    }


ORDER = {"LIKELY FIXED": 0, "MANUAL": 1, "STILL LIVE": 2}
ICON = {"LIKELY FIXED": "🟢", "MANUAL": "⚪", "STILL LIVE": "🔵"}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--label", help="only check issues with this label")
    ap.add_argument("--json", action="store_true", help="emit JSON")
    args = ap.parse_args()

    if not run(["git", "rev-parse", "--git-dir"]):
        print("error: not inside a git checkout", file=sys.stderr)
        return 2

    issues = open_issues(args.label)
    results = sorted(
        (assess(i) for i in issues),
        key=lambda r: (ORDER.get(r["verdict"], 9), r["number"] or 0),
    )

    if args.json:
        print(json.dumps(results, indent=2))
        return 0

    scope = f" (label: {args.label})" if args.label else ""
    print(f"\nOpen-issue verification — {len(results)} open issue(s){scope}\n")
    if not results:
        print("  no open issues. backlog clear.")
        return 0

    likely = [r for r in results if r["verdict"] == "LIKELY FIXED"]
    for r in results:
        print(f"{ICON[r['verdict']]} #{r['number']}  [{r['verdict']}]  {r['title']}")
        print(f"    {r['note']}")
        for e in r["evidence"][:6]:
            print(f"      • {e}")
        if r["evidence"][6:]:
            print(f"      • … and {len(r['evidence']) - 6} more")
        print()

    if likely:
        print("─" * 72)
        print("Suggested closes (review each first — these are hints, not proof):\n")
        for r in likely:
            print(
                f"  gh issue close {r['number']} "
                f"-c \"Appears resolved — cited files changed since filing. "
                f"Closing after review.\""
            )
        print()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
