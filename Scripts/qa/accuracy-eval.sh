#!/usr/bin/env bash
#
# Olma transcription-accuracy eval — word-error-rate (WER) regression net.
#
# Generates speech clips from a committed golden set (macOS `say`, so no
# recordings needed), transcribes each with the REAL on-device engine via a
# DEBUG self-test (AccuracySelfTest → ACCURACY_JSON on stdout), scores per-bucket
# + overall WER, and gates against a committed baseline.
#
# Usage:
#   Scripts/qa/accuracy-eval.sh                    # build, run, print WER report
#   Scripts/qa/accuracy-eval.sh --no-build         # reuse the existing Debug build
#   Scripts/qa/accuracy-eval.sh --update-baseline  # write Scripts/qa/accuracy-baseline.json
#   Scripts/qa/accuracy-eval.sh --gate             # fail (exit 1) on regression vs baseline
#
# Tunables (env): ACCURACY_TOLERANCE (default 0.15), ACCURACY_ABS_FLOOR (default 0.02).
#
# Requires an interactive macOS session (launches the GUI app) on the dev Mac.
# Synthetic TTS audio is clean, so absolute WER is low — this is a REGRESSION
# net (catches model swaps / post-processing changes), not a real-world estimate.
# Add real recordings under fixtures/accuracy/recorded/ (see manifest.json).

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

DO_BUILD=1
DO_GATE=0
DO_UPDATE=0
for a in "$@"; do
  case "$a" in
    --no-build) DO_BUILD=0 ;;
    --gate) DO_GATE=1 ;;
    --update-baseline) DO_UPDATE=1 ;;
    *) echo "unknown arg: $a"; exit 2 ;;
  esac
done

APP="build/Build/Products/Debug/Olma.app"
BIN="$APP/Contents/MacOS/Olma"
DATE="$(date +%Y-%m-%d)"
OUTDIR="output/${DATE}-accuracy"
TMP="_temp/accuracy"
FIXTURES="Scripts/qa/fixtures/accuracy/manifest.json"
BASELINE="Scripts/qa/accuracy-baseline.json"
MANIFEST_TXT="$TMP/manifest.txt"
TRANSCRIPTS="$TMP/transcripts.jsonl"
RUNLOG="$TMP/run.out"
mkdir -p "$OUTDIR" "$TMP"

say() { printf '\n==> %s\n' "$1"; }

# ── Build ────────────────────────────────────────────────────────────────────
if [[ $DO_BUILD == 1 ]]; then
  say "Building Debug app (run.sh build)"
  ./run.sh build > "$TMP/build.log" 2>&1 || { echo "build failed — see $TMP/build.log"; exit 1; }
fi
[[ -x "$BIN" ]] || { echo "no Debug binary at $BIN (build first)"; exit 1; }

# ── Generate / normalise clips → 16kHz mono WAV named <id>.wav ────────────────
say "Generating golden-set clips"
python3 - "$FIXTURES" "$TMP" "$MANIFEST_TXT" <<'PY'
import json, os, subprocess, sys
fixtures_path, tmp, manifest_txt = sys.argv[1], sys.argv[2], sys.argv[3]
fixtures_dir = os.path.dirname(fixtures_path)
data = json.load(open(fixtures_path))
paths = []
for e in data["entries"]:
    wav = os.path.abspath(os.path.join(tmp, f"{e['id']}.wav"))
    if e.get("audio"):  # real recording: convert to 16k mono WAV
        src = os.path.join(fixtures_dir, e["audio"])
        subprocess.run(["afconvert", src, wav, "-d", "LEI16@16000", "-c", "1", "-f", "WAVE"],
                       check=True, stdout=subprocess.DEVNULL)
    else:               # TTS: say the `speak` form (defaults to `text`) → 16k mono WAV
        aiff = os.path.join(tmp, f"{e['id']}.aiff")
        say_cmd = ["say"]
        if e.get("voice"):
            say_cmd += ["-v", e["voice"]]
        say_cmd += ["-o", aiff, e.get("speak", e["text"])]
        subprocess.run(say_cmd, check=True)
        subprocess.run(["afconvert", aiff, wav, "-d", "LEI16@16000", "-c", "1", "-f", "WAVE"],
                       check=True, stdout=subprocess.DEVNULL)
    paths.append(wav)
open(manifest_txt, "w").write("\n".join(paths) + "\n")
print(f"  {len(paths)} clips → {tmp}")
PY

# ── Run the app in accuracy mode (one launch, warm model, all clips) ──────────
say "Transcribing with the real engine"
killall Olma >/dev/null 2>&1 || true
sleep 0.6
( "$BIN" --accuracy-test --accuracy-manifest "$ROOT/$MANIFEST_TXT" >"$RUNLOG" 2>&1 ) &
pid=$!
waited=0
while kill -0 "$pid" 2>/dev/null; do
  sleep 0.5; waited=$((waited+1))
  if (( waited > 600 )); then kill "$pid" 2>/dev/null || true; break; fi  # 300s cap
done
killall Olma >/dev/null 2>&1 || true

# ── Collect ACCURACY_JSON lines ───────────────────────────────────────────────
grep '^ACCURACY_JSON ' "$RUNLOG" | sed 's/^ACCURACY_JSON //' > "$TRANSCRIPTS" || true
COUNT=$(wc -l < "$TRANSCRIPTS" | tr -d ' ')
if [[ "$COUNT" == "0" ]]; then
  echo "✗ no ACCURACY_JSON lines captured — see $RUNLOG" >&2
  exit 1
fi
say "Captured $COUNT transcripts → scoring"

# ── Score / gate / update ─────────────────────────────────────────────────────
REPORT_ARGS=(--fixtures "$FIXTURES" --transcripts "$TRANSCRIPTS" --outdir "$OUTDIR"
             --tolerance "${ACCURACY_TOLERANCE:-0.15}" --abs-floor "${ACCURACY_ABS_FLOOR:-0.02}")
[[ $DO_UPDATE == 1 ]] && REPORT_ARGS+=(--update-baseline "$BASELINE")
[[ $DO_GATE == 1 ]] && REPORT_ARGS+=(--gate --baseline "$BASELINE")

python3 Scripts/qa/accuracy_report.py "${REPORT_ARGS[@]}"
rc=$?
say "Saved: $OUTDIR/summary.txt, $OUTDIR/metrics.json"
exit $rc
