# Olma experience rubric + report format

The scoring contract for the Phase 3 computer-use run (`olma-qa-runner`). The
agent drives the **whole live app** as a human would, pushes the edge cases
below, and scores the experience against these dimensions, then emits the report
in the template at the bottom. Pair with `olma-qa-runner.md` (how to drive) and
the deterministic suites (the objective backbone — cite their pass/fail as
evidence, don't re-judge what they already prove).

Olma's bar is consumer "it just works" (no technical setup, no jargon, no dead
ends). Score against that bar, not a power-user one.

## Scoring dimensions

Each dimension scored **0–5**, then weighted. Anchor every score to evidence (a
screenshot path or an AX dump) — never score from expectation.

| # | Dimension | Weight | What it measures |
|---|-----------|--------|------------------|
| 1 | **Goal completion** | 30% | Can a real user finish each core job unaided? (onboard, dictate→paste, switch mode, change a setting). A job that can't be completed is the worst failure. |
| 2 | **No dead ends** | 20% | Every screen has a forward path AND an escape (back/close/esc). No state you can't leave, no button that goes nowhere, no modal that traps. |
| 3 | **Integrity (no broken parts)** | 20% | Nothing crashes, mis-renders, truncates, shows placeholder/wrong copy, or has a non-functional control. **Leftover names "Cone"/"Gist"/"Whisper" are bugs.** |
| 4 | **Feedback & clarity** | 10% | The app says what's happening: states are legible, errors are plain-English with a next step, loading/progress is shown, labels are unambiguous. |
| 5 | **Recoverability** | 10% | Failure paths degrade gracefully with a way forward — no mic, mic/AX denied, no network. No silent failure. |
| 6 | **Polish & consistency** | 10% | Visual consistency, alignment, smooth animation, no jank/flicker; pill feels snappy (latency is a feature here). |

**Score per dimension (anchors):**

- **5** — Flawless; nothing to fix.
- **4** — Works; one or two cosmetic nits.
- **3** — Works but with friction a user would notice.
- **2** — Completable only with effort / a confusing detour.
- **1** — Mostly broken; most users would fail or give up.
- **0** — Blocked: crash, dead end, or job impossible.

**Overall** = Σ(dimension ÷ 5 × weight), reported as **/100**. Any dimension at
**0** caps the overall at **49 (FAIL)** regardless of the others — a single dead
end or crash means the build isn't shippable.

Verdict bands: **90–100** ship · **75–89** ship with follow-ups · **50–74**
needs work · **<50** not shippable.

## Bug severity

| Severity | Definition |
|----------|------------|
| **Critical** | Crash, data loss, job impossible, or pasted-text corruption. |
| **High** | Core job completable only with a workaround; dead end; wrong/placeholder copy in a user-visible place. |
| **Medium** | Confusing flow, missing feedback, recoverable error handled poorly. |
| **Low** | Cosmetic: alignment, spacing, minor copy, animation nit. |

## Coverage map — sweep all of it

Mark each PASS / FAIL / SKIPPED (+ why). "Even down to settings" means every pane
and every control.

**Onboarding** — all 7 steps; email-validation gate; permission prompts; "skip
download → use cloud" branch; back/forward; progress dots; completion → home.

**Menu bar** — Language / Mode / Microphone submenus populate, select, and persist.

**Recording & pill** — hotkey start/stop; hold-to-record vs tap-to-toggle (both
settings); pill states idle→recording→transcribing→(formatting)→done; paste lands
in the focused field; minimal vs default pill style.

**Modes** — switch each mode in menu + pill chip; dictation vs rewriting; chip/icon
updates; rewriting modes grey out when AI cap exhausted.

**Settings / Preferences — every pane, every control:**
- General: paste-at-cursor, sound cues, pill style, language.
- Shortcuts: record a new hotkey; conflict warning; hold-to-record toggle.
- Modes editor: create / edit / delete a mode; prompt + examples; per-mode options.
- Vocabulary + find/replace: add, edit, remove; confirm they affect output.
- Email greeting / sign-off (email mode).
- Engine: on-device vs cloud (BYOK key entry, validation, error on bad key).
- Any reset / "open Documents" / about / support links.

**History / dashboard** — recordings list, stats, any row actions.

## Edge cases — provoke them

- Empty / silent / sub-1s recording → "Too short" hint, clean dismiss.
- Very long recording → max-duration auto-stop.
- Rapid hotkey spam (start/stop/start fast) → no stuck pill, no double-record.
- Switch mode mid-recording.
- No microphone connected; mic permission denied; mic revoked mid-session.
- Accessibility not granted → "copied, not pasted" hint (not silent failure).
- Unicode / emoji / very long transcript paste; paste into a non-Latin keyboard layout.
- Quit mid-transcription → no crash, no orphaned state on relaunch.
- Light vs dark appearance; multiple displays (pill positioning).

## Report template

Write to `output/qa-experience-<YYYY-MM-DD>.md` (gitignored).

```markdown
# Olma experience report — <date>
Build: <commit> · Run: computer-use (olma-qa-runner) · Tester: <model>

## Verdict: <NN>/100 — <ship / ship with follow-ups / needs work / not shippable>
<One paragraph: the headline. What works, the single biggest problem.>

## Scores
| Dimension | Score /5 | Weight | Notes |
|-----------|----------|--------|-------|
| Goal completion | x | 30% | … |
| No dead ends | x | 20% | … |
| Integrity | x | 20% | … |
| Feedback & clarity | x | 10% | … |
| Recoverability | x | 10% | … |
| Polish & consistency | x | 10% | … |
(Note any dimension at 0 and the resulting cap.)

## Bugs (ranked)
1. [Critical] <title> — <repro> — evidence: /tmp/olma-qa/<shot>.png — dim: <#>
2. [High] …

## Dead ends / broken parts
- <screen> — <what traps or doesn't work>

## Top improvements (prioritised)
1. <highest-leverage fix> — why it matters — rough effort.

## Coverage
Tested: <list>. Skipped: <list + why> (e.g. no BlackHole → speech scenarios).
Never let a SKIP read as a PASS.
```
