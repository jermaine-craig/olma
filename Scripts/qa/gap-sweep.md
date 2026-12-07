# Scheduled gap-sweep

An adversarial **find → verify → dedup → file** loop that hunts for real defects
across the codebase and opens a GitHub issue for each *new* verified finding —
without re-filing things it has already seen.

Two halves, because a Workflow script has no filesystem/`gh` access:

| Half | File | Does |
|------|------|------|
| Find + verify (multi-agent) | `gap-sweep.workflow.js` | Fans out one finder per review dimension, then spawns skeptic agents to **refute** each finding; only unanimous-real findings survive. Returns `{ findings: [...] }`. |
| Dedup + file (deterministic) | `gap_sweep.py` | Dedups verified findings against the persistent ledger (and/or existing issues), writes proposed-issue markdown, and (with `--open-issues`) files GitHub issues for **new** findings only. |

Dedup identity is `sha1(file + normalised-title)` (line numbers drift, so they're
excluded) — see `issue_ledger.py`. Every filed issue embeds a
`<!-- olma-gap-sweep:<key> -->` marker so the seen-set can be rebuilt from
GitHub itself on a fresh checkout.

## Run it manually

```sh
# 1. Run the find+verify workflow (opt-in: needs Workflow/ultracode), then save
#    its returned `findings` array to a JSON file, e.g. _temp/gap-findings.json

# 2. Dry run — propose issues + update the ledger, file nothing:
python3 Scripts/qa/gap_sweep.py --findings _temp/gap-findings.json --run-id "$(date +%Y-%m-%d)"

# 3. Review output/<date>-gap-sweep/proposed/*.md, then actually file:
python3 Scripts/qa/gap_sweep.py --findings _temp/gap-findings.json --run-id "$(date +%Y-%m-%d)" --open-issues
```

The ledger defaults to `output/issue-ledger.json` (gitignored). For a run that
can't see a prior ledger, add `--seed-from-gh` to reconstruct the seen-set from
existing `nightly-audit`-labelled issues first.

## Schedule it (weekly cloud routine)

Wire as a `/schedule` cloud routine. Because the cloud checkout is fresh each
run, rely on `--seed-from-gh` for dedup rather than the local ledger file. Keep
the routine least-privilege (it only needs the repo + `gh`). Suggested prompt:

> Run the Olma gap-sweep. Invoke the workflow at `Scripts/qa/gap-sweep.workflow.js`
> via the Workflow tool. Write its returned `findings` array to
> `_temp/gap-findings.json`. Then run:
> `python3 Scripts/qa/gap_sweep.py --findings _temp/gap-findings.json --run-id <today> --seed-from-gh --open-issues`
> Post a one-line summary (new issues filed, with links) to the #olma Slack channel.

This complements the existing nightly auditor: the nightly auditor is broad and
re-derives issues each night; the gap-sweep is adversarially verified and
**deduped**, so it only adds signal, never noise.

## Tests

```sh
Scripts/qa/test-evals.sh
```
