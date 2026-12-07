#!/usr/bin/env bash
#
# Pre-release quality gate — runs the Mac-only regression evals against committed
# baselines and fails if anything regressed. This is the "schedule" for the
# accuracy + latency gates: they drive the live GUI app (window server, Parakeet
# model, Screen Recording for the pill step), so they CAN'T run in a headless
# cloud routine — they run here, on the dev Mac, at the moment they matter most.
#
# Usage:
#   Scripts/qa/pre-release-check.sh              # accuracy + latency gates
#   Scripts/qa/pre-release-check.sh --no-latency # accuracy only (latency is slow + needs Screen Recording)
#
# Builds the Debug app once (the self-tests are #if DEBUG), then runs both evals
# with --no-build. Run it in a foreground terminal on the dev Mac — launched from
# a detached/background shell the GUI app never gets a run loop and the self-tests
# never fire. Exit non-zero on any regression, so a release script can gate on it.

set -euo pipefail
cd "$(dirname "$0")/../.."

DO_LATENCY=1
[[ "${1:-}" == "--no-latency" ]] && DO_LATENCY=0

echo "▸ Building Debug app once for the self-tests…"
./run.sh build >/dev/null 2>&1 || { echo "✗ build failed"; exit 1; }

rc=0

echo
echo "▸ Accuracy gate (WER vs Scripts/qa/accuracy-baseline.json)"
Scripts/qa/accuracy-eval.sh --no-build --gate || rc=1

if [[ $DO_LATENCY == 1 ]]; then
  echo
  echo "▸ Latency gate (medians vs Scripts/qa/latency-baseline.json)"
  echo "  (needs Screen Recording + mic permission; ~15-20 min)"
  Scripts/qa/latency-bench.sh --no-build --gate || rc=1
else
  echo
  echo "▸ Latency gate skipped (--no-latency)"
fi

echo
if [[ $rc == 0 ]]; then
  echo "✓ PRE-RELEASE GATES PASSED"
else
  echo "✗ PRE-RELEASE GATES FAILED — a metric regressed past baseline tolerance."
fi
exit $rc
