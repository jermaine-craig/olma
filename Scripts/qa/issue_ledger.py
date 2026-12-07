"""Persistent ledger of audit findings, so the scheduled gap-sweep only opens
issues for findings it has never seen before.

A finding's identity is (file, normalised-title) hashed to a stable key — line
numbers drift between runs, so they're deliberately excluded. The ledger is a
small JSON file committed under output/ (gitignored) or kept by the routine.
"""
from __future__ import annotations

import hashlib
import json
import os
import re

_WS = re.compile(r"\s+")


def _norm_title(title: str) -> str:
    return _WS.sub(" ", title.strip().lower()).rstrip(".!?,;:")


def finding_key(finding: dict) -> str:
    """Stable identity for a finding: sha1 of file + normalised title."""
    basis = f"{finding.get('file', '')}|{_norm_title(finding.get('title', ''))}"
    return hashlib.sha1(basis.encode("utf-8")).hexdigest()[:16]


def load(path: str) -> dict:
    """Load a ledger, or return an empty one if the file is missing/corrupt."""
    if not os.path.exists(path):
        return {"findings": {}}
    try:
        with open(path) as f:
            data = json.load(f)
        data.setdefault("findings", {})
        return data
    except (json.JSONDecodeError, OSError):
        return {"findings": {}}


def save(path: str, ledger: dict) -> None:
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w") as f:
        json.dump(ledger, f, indent=2, sort_keys=True)


def partition(findings: list[dict], ledger: dict) -> tuple[list[dict], list[dict]]:
    """Split findings into (new, seen) based on the ledger's known keys."""
    known = ledger.get("findings", {})
    new, seen = [], []
    for f in findings:
        (seen if finding_key(f) in known else new).append(f)
    return new, seen


def record(ledger: dict, findings: list[dict], *, run_id: str) -> int:
    """Add unseen findings to the ledger; bump last_seen on known ones.

    Returns the count of newly added findings.
    """
    store = ledger.setdefault("findings", {})
    added = 0
    for f in findings:
        key = finding_key(f)
        if key in store:
            store[key]["last_seen"] = run_id
        else:
            store[key] = {
                "title": f.get("title", ""),
                "file": f.get("file", ""),
                "first_seen": run_id,
                "last_seen": run_id,
            }
            added += 1
    return added
