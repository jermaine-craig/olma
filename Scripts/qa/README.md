# Olma QA harness

Automated QA that simulates the core user loop and verifies features work, so a
human doesn't have to re-run the same checks every build. Three tiers:

1. **Behaviour scenarios** (Phase 1) — deterministic end-to-end of the
   speech → transcribe → post-process → paste loop.
2. **Visual snapshots** (Phase 2) — pixel comparison of the pill and
   onboarding against committed references.
3. **Computer-use** (Phase 3) — a driver + agent runbook that drives the live
   app and judges via screenshots. Interactive; not part of the headless run.

`Scripts/qa/run-qa.sh` (no arg) runs the two deterministic tiers (1 + 2).

## What it does

Drives the **real product loop** with the only two non-deterministic,
hardware-bound dependencies faked:

```
scripted speech ──▶ TranscriptionService ──▶ OutputProcessor ──▶ (real TextEdit field)
  (FakeEngine)        (real plumbing)        (vocab/replace/        (accessibility
                                              rewrite/autocap)        read-back)
```

The user's **speech** is represented by a `FakeTranscriptionEngine` returning a
scripted transcript — there's no way to synthesise real speech, so this is the
honest stand-in. Everything downstream is the real code path: the actual
transcription service, the real post-processing pipeline, the real clipboard
paste. One scenario goes the last mile and asserts the text lands verbatim in a
live TextEdit window via accessibility.

Each scenario asserts the **exact** text a user would get, so a regression in
transcription dispatch, find/replace, vocabulary casing, autocapitalisation, or
rewrite-mode fallback fails the build with the scenario named.

## Run it

```sh
Scripts/qa/run-qa.sh
```

Deterministic and headless-safe. The one real-field paste scenario auto-skips
unless the process has Accessibility permission (so CI skips it cleanly; the
exhaustive paste-mechanics matrix lives in `ClipboardUtilPasteIntegrationTests`).

## Add a scenario (this is the point)

Adding QA coverage for a feature is **one line** in `scenarios` inside
`OlmaTests/OlmaQAScenarioTests.swift`:

```swift
QAScenario(
    name: "find/replace fixes a mis-transcription mid-sentence",
    spoken: "teh cat sat down",
    replacements: ["teh": "the"],
    expect: "The cat sat down"
),
```

`QAScenario` fields: `name`, `spoken` (what the engine returns), `modeKey`
(default `"dictation"`), `replacements`, `vocabulary`, and `expect` (exact final
text). The harness handles preferences snapshot/restore so scenarios are
isolated and the running app's real settings are untouched.

## Visual snapshots (Phase 2)

Pixel-compares key surfaces against committed reference PNGs under
`OlmaTests/__Snapshots__/`. Catches layout, spacing, label, and truncation
regressions the behaviour tier can't see. Covered so far:

- The floating recorder pill in each state (idle, recording, processing, done).
- The onboarding welcome screen (first impression).

Add a surface → add a `Snapshot.assert(...)` in the matching `*SnapshotTests.swift`.

Onboarding beyond the welcome step isn't snapshotted yet: several steps depend
on live machine state (permissions granted, model downloaded) or embed an
`NSViewRepresentable`, so they'd need injectable seams to be deterministic.

Re-record references after an *intended* visual change:

```sh
OLMA_SNAPSHOT_RECORD=1 in the test process environment, then run the suite.
```

When a reference doesn't exist yet, the first run records it and passes (commit
the PNG). Otherwise the run verifies and fails on drift, writing
`<name>.failure.png` next to the reference for eyeballing.

Rendering note: two render modes, chosen per surface via `usesAppKitHosting`.
Default is `ImageRenderer` (the real SwiftUI layout engine — faithful text
wrapping). The pill passes `usesAppKitHosting: true` because it embeds a
`VisualEffectBlur` (`NSViewRepresentable`) that `ImageRenderer` can't draw —
hosting renders the full AppKit tree but mis-measures wrapping text, so it's
reserved for single-line content like the pill. The views themselves are
untouched (the pill's render path is latency-sensitive); determinism comes from
pinning state in the tests (`selectedMode`, `recorderPillStyle`,

## Files

- `OlmaTests/OlmaQAHarness.swift` — `FakeTranscriptionEngine`, `QAScenario`,
  the pipeline runner, the silent-WAV fixture, and the TextEdit accessibility probe.
- `OlmaTests/OlmaQAScenarioTests.swift` — the scenario list and assertions.
- `OlmaTests/SnapshotSupport.swift` — the dependency-free record-or-verify snapshot engine (both render modes).
- `OlmaTests/PillSnapshotTests.swift` — the pill state snapshots.
- `OlmaTests/OnboardingSnapshotTests.swift` — the onboarding welcome snapshot.
- `OlmaTests/__Snapshots__/` — committed reference PNGs.
- `Scripts/qa/olma-qa.sh` — the Phase 3 computer-use driver (see below).
- `.claude/agents/olma-qa-runner.md` — the agent runbook for the live-app tier.
- `Olma/TranscriptionService.swift` — `installEngineForTesting(_:)`, a tiny
  `#if DEBUG` seam (never compiled into Release) that lets the harness inject the
  fake engine.

## Computer-use (Phase 3)

The exploratory tier: a driver that runs the **live** app and an agent that acts
as a **human QA tester for the whole app** — sweeps every surface (including all
settings), provokes edge cases, and scores the experience into a report.
Interactive (needs granted permissions), so it's not part of the headless
`run-qa.sh`.

- `Scripts/qa/olma-qa.sh` — `build | launch | main | record | key | type | shot |
  ax | pause | quit` (+ audio injection, below). Builds + ad-hoc signs, stages to
  `$TMPDIR`, drives the app with synthetic input, captures screenshots + the
  accessibility tree.
- `.claude/agents/olma-qa-runner.md` — the agent runbook: *how to drive*.
- `Scripts/qa/experience-rubric.md` — *what to test and how to score*: the
  full-app coverage map, edge-case catalogue, the 6-dimension rubric (goal
  completion, no dead ends, integrity, feedback, recoverability, polish → /100),
  and the report template. Output → `output/qa-experience-<date>.md`.

Invoke it (once permissions are granted) with the `olma-qa-runner` agent — e.g.
"run an experience QA pass on the current build and give me the scored report."

**Prerequisites:** the terminal/agent process needs Screen Recording +
Accessibility; the staged Olma needs Microphone + Accessibility. Run it AFK;
synthetic input fights a human using the Mac.

**Audio injection** (for speech scenarios) is built into the driver:

```sh
olma-qa.sh audio-setup                       # installs SwitchAudioSource + BlackHole
olma-qa.sh audio-check                        # readiness report
olma-qa.sh say-fixture "the quick brown fox" /tmp/olma-qa/fox.wav
olma-qa.sh dictate /tmp/olma-qa/fox.wav       # record → feed → record
```

`say-fixture` synthesises a known phrase via macOS TTS; `feed` plays it into the
mic by flipping the default input + output to BlackHole (a virtual device whose
output loops to its input) and restoring them after. The app's latency-sensitive
audio path is **not** modified — injection is fully external. SwitchAudioSource
installs cleanly; BlackHole is an audio *driver* and needs one-time admin
approval, so `audio-setup` may require a manual confirm.

## Regression evals (quantitative gates)

Beyond pass/fail tiers, three quantitative nets track the metrics that define a
good build. Each writes a `metrics.json`, compares it to a committed baseline,
and can **fail the build on regression** (`--gate`) or refresh the baseline
(`--update-baseline`). The shared gate logic is `baseline_gate.py` (regress when
a metric exceeds baseline by >tolerance AND >abs-floor).

### Transcription accuracy (WER)

`Scripts/qa/accuracy-eval.sh` — the core promise of the app, finally guarded.
Generates speech clips from a committed golden set (macOS `say`, no recordings
needed), transcribes each with the **real** engine via a DEBUG self-test
(`AccuracySelfTest` → `ACCURACY_JSON`), and scores per-bucket + overall
word-error-rate against `accuracy-baseline.json`.

```sh
Scripts/qa/accuracy-eval.sh --update-baseline   # first run: record the baseline
Scripts/qa/accuracy-eval.sh --gate              # fail if WER regresses past tolerance
```

Golden set: `fixtures/accuracy/manifest.json`, bucketed (prose/numbers/
punctuation/jargon/mixed). `speak` (what `say` vocalises) is decoupled from
`text` (the expected transcript) so "four hundred and twenty pounds" → "£420"
scores clean. TTS audio is clean, so this is a **regression net**, not a
real-world accuracy estimate; drop human recordings in `fixtures/accuracy/recorded/`
(with an `audio` field) to add real coverage.

### Latency SLO gate

`Scripts/qa/latency-bench.sh` now writes `metrics.json` (median per metric) and
gates against `latency-baseline.json`:

```sh
Scripts/qa/latency-bench.sh --update-baseline   # record medians as the SLO
Scripts/qa/latency-bench.sh --gate              # fail if a median regresses >15%
```

Turns the "no latency regressions" rule into an automated guardrail. Tune with
`LATENCY_TOLERANCE`.

### Scheduled gap-sweep

`gap-sweep.workflow.js` + `gap_sweep.py` — an adversarial find→verify→dedup→file
loop that opens a GitHub issue for each *new* verified defect only. See
`gap-sweep.md`.

### Eval-lib tests

The Python scorers/gates are unit-tested (stdlib only):

```sh
Scripts/qa/test-evals.sh
```

## Roadmap

- **More onboarding snapshots** — needs injectable permission/model/mode seams so
  the permission and engine-download steps render deterministically.
- **Unattended Phase 3** — once BlackHole is approved on the CI/dev machine, the
  speech scenarios run end-to-end without a human; until then `audio-setup` is a
  one-time manual approval.
