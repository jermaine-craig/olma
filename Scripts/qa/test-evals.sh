#!/usr/bin/env bash
# Unit tests for the eval/gate Python libs (wer, baseline_gate, issue_ledger,
# accuracy_report, gap_sweep). Fast + dependency-free (stdlib unittest).
set -euo pipefail
cd "$(dirname "$0")/../.."
python3 -m unittest discover -s Scripts/qa/tests -p 'test_*.py' "$@"
