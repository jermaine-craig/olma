#!/usr/bin/env bash
#
# Olma latency benchmark — empirical cold-start / pill-warmed / first-transcribe
# (cold & warm) / pill-render measurements with summary statistics.
#
#
# Drives a DEBUG build of Olma:
#   - `--latency-test cold|warm --latency-audio <wav>`  (LatencySelfTest → stdout JSON)
#   - `--measure-pill-shows N`                          (PillMeasurementRunner → stdout)
# Each run self-exits; we capture stdout and aggregate with python3.
#
# Usage:
#   Scripts/qa/latency-bench.sh                  # build, then 10 cold + 10 warm + pill
#   Scripts/qa/latency-bench.sh --no-build       # reuse the existing Debug build
#   Scripts/qa/latency-bench.sh --update-baseline# write Scripts/qa/latency-baseline.json
#   Scripts/qa/latency-bench.sh --gate           # fail (exit 1) on >tolerance regression
#   COLD_RUNS=5 WARM_RUNS=5 Scripts/qa/latency-bench.sh
#
# Tunable (env): LATENCY_TOLERANCE (default 0.15 = fail if a median regresses >15%).
#
# Requires: an interactive macOS session (launches the GUI app), Screen
# Recording + mic permission for the pill-render step. Run on the dev Mac.

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

COLD_RUNS="${COLD_RUNS:-10}"
WARM_RUNS="${WARM_RUNS:-10}"
PILL_SHOWS="${PILL_SHOWS:-11}"   # 1 cold + 10 warm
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
BASELINE="Scripts/qa/latency-baseline.json"

APP="build/Build/Products/Debug/Olma.app"
BIN="$APP/Contents/MacOS/Olma"
DATE="$(date +%Y-%m-%d)"
OUTDIR="output/${DATE}-latency-bench"
TMP="_temp/latency-bench"
CLIP="$TMP/clip.wav"
SAMPLES="$OUTDIR/samples.jsonl"
PILLLOG="$TMP/pill.out"
mkdir -p "$OUTDIR" "$TMP"
: > "$SAMPLES"

say() { printf '\n==> %s\n' "$1"; }

# ── Build ────────────────────────────────────────────────────────────────────
if [[ $DO_BUILD == 1 ]]; then
  say "Building Debug app (run.sh build)"
  ./run.sh build > "$TMP/build.log" 2>&1 || { echo "build failed — see $TMP/build.log"; exit 1; }
fi
[[ -x "$BIN" ]] || { echo "no Debug binary at $BIN (build first)"; exit 1; }

# ── Speech clip (real words so the transcribe does real work) ────────────────
say "Generating speech clip with say + afconvert"
say -o "$TMP/clip.aiff" "The quick brown fox jumps over the lazy dog. Olma turns speech into text on your Mac."
afconvert "$TMP/clip.aiff" "$CLIP" -d LEI16@16000 -c 1 -f WAVE >/dev/null
CLIP_ABS="$ROOT/$CLIP"

# ── One launcher: run BIN with args, capture stdout, wait for self-exit ───────
# $1 = label, $2.. = args. Echoes the captured stdout path.
run_app() {
  local label="$1"; shift
  local logf="$TMP/run-${label}.out"
  killall Olma >/dev/null 2>&1 || true
  sleep 0.6
  ( "$BIN" "$@" >"$logf" 2>&1 ) &
  local pid=$!
  local waited=0
  while kill -0 "$pid" 2>/dev/null; do
    sleep 0.5; waited=$((waited+1))
    if (( waited > 240 )); then kill "$pid" 2>/dev/null || true; break; fi  # 120s cap
  done
  killall Olma >/dev/null 2>&1 || true
  echo "$logf"
}

# Capture one LatencySelfTest run: stamp t0, run, merge t0 into the JSON line.
capture_self_test() {
  local mode="$1"
  local t0; t0="$(python3 -c 'import time;print(repr(time.time()))')"
  local logf; logf="$(run_app "$mode" --latency-test "$mode" --latency-audio "$CLIP_ABS")"
  local line; line="$(grep -m1 '^LATENCY_JSON ' "$logf" 2>/dev/null | sed 's/^LATENCY_JSON //' || true)"
  if [[ -z "$line" ]]; then
    echo "   ! $mode run produced no LATENCY_JSON (see $logf)" >&2
    return 0
  fi
  python3 -c "import json,sys;o=json.load(sys.stdin);o['_t0']=$t0;print(json.dumps(o))" <<<"$line" >> "$SAMPLES"
}

# ── Pre-cache the model so 'cold' never includes a one-off download ───────────
say "Warming model download (discarded)"
run_app warmup --latency-test warm --latency-audio "$CLIP_ABS" >/dev/null

# ── Cold runs ────────────────────────────────────────────────────────────────
say "Cold launches ($COLD_RUNS)"
for i in $(seq 1 "$COLD_RUNS"); do printf '  cold %d/%d\n' "$i" "$COLD_RUNS"; capture_self_test cold; done

# ── Warm runs ────────────────────────────────────────────────────────────────
say "Warm launches ($WARM_RUNS)"
for i in $(seq 1 "$WARM_RUNS"); do printf '  warm %d/%d\n' "$i" "$WARM_RUNS"; capture_self_test warm; done

# ── Pill render (PillMeasurementRunner, cold=first show / warm=rest) ──────────
say "Pill render ($PILL_SHOWS shows)"
PILLLOG="$(run_app pill --measure-pill-shows "$PILL_SHOWS")"

# ── Aggregate ────────────────────────────────────────────────────────────────
say "Aggregating"
python3 - "$SAMPLES" "$PILLLOG" "$OUTDIR" <<'PY'
import json, sys, statistics as st, re, os

samples_path, pill_path, outdir = sys.argv[1], sys.argv[2], sys.argv[3]

cold_start, pill_warmed, cold_tx, warm_tx = [], [], [], []
for ln in open(samples_path):
    ln = ln.strip()
    if not ln: continue
    o = json.loads(ln)
    t0 = o.get("_t0"); ar = o.get("appReadyEpoch")
    if t0 and ar: cold_start.append((ar - t0) * 1000.0)
    if o.get("mode") == "warm":
        pc = o.get("prewarmCompleteEpoch")
        if t0 and pc: pill_warmed.append((pc - t0) * 1000.0)
        warm_tx += [float(x) for x in o.get("warmTranscribeMs", [])]
    elif o.get("mode") == "cold":
        if o.get("coldTranscribeMs") is not None: cold_tx.append(float(o["coldTranscribeMs"]))

# pill render: parse DEBUG-print lines from PillMeasurementRunner
pill_cold, pill_warm = [], []
if os.path.exists(pill_path):
    for ln in open(pill_path):
        if "ready-to-record latency" not in ln: continue
        m = re.search(r"elapsed_ms=([0-9.]+)", ln); c = re.search(r"cold=(true|false)", ln)
        if not m: continue
        (pill_cold if (c and c.group(1) == "true") else pill_warm).append(float(m.group(1)))

def p90(v):
    if not v: return None
    s = sorted(v); k = max(0, int(round(0.9 * (len(s) - 1)))); return s[k]
def stats(v):
    if not v: return None
    return dict(n=len(v), min=min(v), median=st.median(v), p90=p90(v),
                max=max(v), mean=st.mean(v), stdev=(st.pstdev(v) if len(v) > 1 else 0.0))

metrics = [
    ("Cold-start (launch->ready)",        cold_start),
    ("Pill fully warmed (launch->prewarm)",pill_warmed),
    ("First transcribe (cold)",           cold_tx),
    ("First transcribe (warm)",           warm_tx),
    ("Pill render (trigger->recording)",  pill_cold + pill_warm),
    ("  - pill render cold",              pill_cold),
    ("  - pill render warm",             pill_warm),
]

hdr = f"{'metric':<38}{'n':>4}{'min':>9}{'median':>9}{'p90':>9}{'max':>9}{'mean':>9}{'stdev':>9}   (ms)"
lines = [hdr, "-" * len(hdr)]
for name, v in metrics:
    s = stats(v)
    if not s: lines.append(f"{name:<38}{'-':>4}   (no samples)"); continue
    lines.append(f"{name:<38}{s['n']:>4}{s['min']:>9.1f}{s['median']:>9.1f}{s['p90']:>9.1f}"
                 f"{s['max']:>9.1f}{s['mean']:>9.1f}{s['stdev']:>9.1f}")
table = "\n".join(lines)
print("\n" + table + "\n")

open(os.path.join(outdir, "summary.txt"), "w").write(table + "\n")
with open(os.path.join(outdir, "raw.csv"), "w") as f:
    f.write("metric,value_ms\n")
    for name, v in metrics:
        if name.startswith("  "): continue
        for x in v: f.write(f"{name},{x:.3f}\n")

# Flat, stable-keyed medians for the regression gate (baseline_gate.py).
keyed = {
    "cold_start": cold_start,
    "pill_warmed": pill_warmed,
    "first_transcribe_cold": cold_tx,
    "first_transcribe_warm": warm_tx,
    "pill_render": pill_cold + pill_warm,
}
flat = {}
for k, v in keyed.items():
    s = stats(v)
    if s: flat[f"{k}.median_ms"] = round(s["median"], 3)
json.dump(flat, open(os.path.join(outdir, "metrics.json"), "w"), indent=2, sort_keys=True)
print(f"Saved: {outdir}/summary.txt, {outdir}/raw.csv, {outdir}/samples.jsonl, {outdir}/metrics.json")
PY

METRICS="$OUTDIR/metrics.json"

# ── Update baseline ───────────────────────────────────────────────────────────
if [[ $DO_UPDATE == 1 ]]; then
  cp "$METRICS" "$BASELINE"
  say "Wrote baseline → $BASELINE"
fi

# ── Gate against baseline ─────────────────────────────────────────────────────
if [[ $DO_GATE == 1 ]]; then
  say "Gating against $BASELINE (tolerance ${LATENCY_TOLERANCE:-0.15})"
  [[ -f "$BASELINE" ]] || { echo "no baseline at $BASELINE — run with --update-baseline first" >&2; exit 2; }
  python3 - "$METRICS" "$BASELINE" "${LATENCY_TOLERANCE:-0.15}" <<'PY'
import json, sys, os
sys.path.insert(0, os.path.join("Scripts", "qa"))
import baseline_gate as bg
current = json.load(open(sys.argv[1]))
baseline = json.load(open(sys.argv[2]))
ok, report = bg.gate(current, baseline, tolerance=float(sys.argv[3]))
print("\n" + bg.format_report(report, unit="ms") + "\n")
if not ok:
    sys.stderr.write("✗ LATENCY REGRESSION — a median exceeded baseline tolerance.\n")
    sys.exit(1)
print("✓ latency within baseline tolerance")
PY
fi

say "Done"
