# Rewrite quality eval (Email / Formatted)

How the harness evaluates the non-deterministic rewriting modes on longer voice
notes. Two stages: a structural test that runs the real on-device rewrite and
captures the output, then an LLM-judge quality pass over the capture.

## Why this is separate from the deterministic suite

Email/Formatted rewrites run on-device Apple Foundation Models — the wording
changes every run, so exact-match is impossible. The deterministic matrix
(`OlmaQAMatrixTests`) covers everything that *is* exact-matchable (dictation,
find/replace, vocabulary, autocapitalise, combinations). This eval covers the
one thing it can't: is the rewritten email/list actually good?

## Stage 1 — capture (automated, on a capable Mac)

```sh
Scripts/qa/run-qa.sh RewriteEvalTests
```

`RewriteEvalTests` feeds long scripted "dictations" through the real rewrite,
asserts lenient structural invariants (non-empty, line breaks, key content
preserved, greeting/signoff prefs respected), and writes every input→output
pair to `output/rewrite-eval-capture.md`. Skips cleanly if Apple Intelligence
isn't available or the build isn't entitled.

The structural assertions are deliberately loose — they catch "the rewrite
dropped everything / ignored the greeting pref / returned raw text", not style.
Style is the judge's job.

## Stage 2 — LLM-judge (the quality score)

Read `output/rewrite-eval-capture.md` and score each input→output pair against
the rubric below. The `olma-qa-runner` agent can do this, or run it inline.
Write the verdict to `output/rewrite-eval-report-<date>.md`.

### Rubric (score each fixture 0–5 per dimension)

| Dimension | What good looks like |
|-----------|----------------------|
| **Content fidelity** | Every fact, ask, and intent from the dictation survives. Nothing important dropped. |
| **No invention** | No facts, names, dates, or commitments the speaker didn't say. Email never addresses or names a recipient who wasn't named. |
| **Structure** | Email: greeting, body, sign-off on their own lines with blank-line separation. Formatted: bullets (`- `) for spoken lists, clean paragraphs otherwise. |
| **Prefs respected** | Email uses the configured greeting word and sign-off name; recipient name only when the speaker said it. |
| **Tone & concision** | Professional, warm, direct; filler / false-starts / repetition removed; not padded. |
| **Cleanliness** | Only the finished text — no preamble, no "Here's your email:", no commentary. |

Overall per fixture: average → /5. Flag any dimension ≤ 2 as a bug with the
offending output quoted. Note systematic issues across fixtures (e.g. "always
adds a subject line", "invents a recipient name") — those are prompt bugs worth
fixing in `DictationMode.defaults`.

## Adding fixtures

Add a `Fixture` to `OlmaTests/RewriteEvalTests.swift`: a rambling `input`, the
`modeKey` ("email"/"formatted"), greeting/signoff prefs, and `mustPreserve`
tokens (distinctive words that must survive). Keep inputs long and messy — the
point is to stress the formatting.
