"""Word-error-rate scoring for Olma's transcription-accuracy eval.

Pure functions: normalise text → tokens, compute WER via Levenshtein DP, and
aggregate a list of (reference, hypothesis) entries into overall + per-bucket
micro-averaged WER. No I/O here so it stays trivially testable; the harness
(accuracy-eval.sh) feeds it ACCURACY_JSON it collected from the app.
"""
from __future__ import annotations

import re

# Keep letters, digits, and intra-word apostrophes (don't, can't); everything
# else becomes a separator. Lowercased so casing never counts as an error.
_TOKEN_RE = re.compile(r"[a-z0-9']+")


def normalise(text: str) -> list[str]:
    """Lowercase, drop punctuation, collapse whitespace → token list."""
    return _TOKEN_RE.findall(text.lower())


def _edit_counts(ref: list[str], hyp: list[str]) -> tuple[int, int, int]:
    """Levenshtein DP over word tokens, returning (sub, del, ins) on the best path."""
    n, m = len(ref), len(hyp)
    # cost[i][j] = edit distance ref[:i] -> hyp[:j]; back[i][j] = move taken.
    cost = [[0] * (m + 1) for _ in range(n + 1)]
    back = [[None] * (m + 1) for _ in range(n + 1)]
    for i in range(1, n + 1):
        cost[i][0] = i
        back[i][0] = "del"
    for j in range(1, m + 1):
        cost[0][j] = j
        back[0][j] = "ins"
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            if ref[i - 1] == hyp[j - 1]:
                cost[i][j] = cost[i - 1][j - 1]
                back[i][j] = "match"
            else:
                sub_c, del_c, ins_c = cost[i - 1][j - 1], cost[i - 1][j], cost[i][j - 1]
                best = min(sub_c, del_c, ins_c)
                cost[i][j] = best + 1
                back[i][j] = "sub" if best == sub_c else ("del" if best == del_c else "ins")
    sub = dele = ins = 0
    i, j = n, m
    while i > 0 or j > 0:
        move = back[i][j]
        if move == "match":
            i, j = i - 1, j - 1
        elif move == "sub":
            sub += 1
            i, j = i - 1, j - 1
        elif move == "del":
            dele += 1
            i -= 1
        else:  # ins
            ins += 1
            j -= 1
    return sub, dele, ins


def score(reference: str, hypothesis: str) -> dict:
    """WER for one pair. WER = (S + D + I) / N, N = reference word count."""
    ref, hyp = normalise(reference), normalise(hypothesis)
    sub, dele, ins = _edit_counts(ref, hyp)
    errors = sub + dele + ins
    n = len(ref)
    return {
        "ref_words": n,
        "sub": sub,
        "del": dele,
        "ins": ins,
        "errors": errors,
        "wer": (errors / n) if n else (0.0 if errors == 0 else 1.0),
    }


def _micro(scored: list[dict]) -> dict:
    """Micro-average: sum errors / sum reference words across entries."""
    errors = sum(s["errors"] for s in scored)
    words = sum(s["ref_words"] for s in scored)
    return {
        "n": len(scored),
        "errors": errors,
        "ref_words": words,
        "wer": (errors / words) if words else 0.0,
    }


def aggregate(entries: list[dict]) -> dict:
    """Score every entry and roll up overall + per-bucket micro WER.

    Each entry: {id?, bucket, reference, hypothesis}.
    """
    scored = []
    for e in entries:
        s = score(e.get("reference", ""), e.get("hypothesis", ""))
        s["id"] = e.get("id")
        s["bucket"] = e.get("bucket", "default")
        scored.append(s)

    buckets: dict[str, dict] = {}
    for name in sorted({s["bucket"] for s in scored}):
        buckets[name] = _micro([s for s in scored if s["bucket"] == name])

    return {"overall": _micro(scored), "buckets": buckets, "entries": scored}
