#!/usr/bin/env bash
#
# merge-check.sh — a trustworthy merge-readiness verdict for open PRs.
#
# Why this exists: CI only runs the security scan on Ubuntu. The macOS build and
# the unit tests are NOT run in CI (manual-only, to save costly macOS minutes),
# so "GitHub says mergeable" does not mean "compiles + tests pass". This closes
# that gap by pairing the GitHub status (CI / mergeable / review) with a LOCAL
# build + unit-test run of the PR's code.
#
# Usage:
#   Scripts/merge-check.sh                 # all open PRs: GitHub status only (fast)
#   Scripts/merge-check.sh <PR#>           # one PR: GitHub status + local build+tests
#   Scripts/merge-check.sh <PR#> --no-build  # one PR: GitHub status only (skip build)
#
# The build runs against your CURRENT checkout. If you ask to build a PR whose
# head branch you don't have checked out, it skips the build and tells you to
# check that branch out first — it never mutates your working tree or silently
# builds the wrong code.
#
# Markers:  PASS = ready   WARN = needs a human call   FAIL = a real blocker
#
set -uo pipefail

ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT" || exit 1

# --- pretty markers (plain text if not a tty) -------------------------------
if [ -t 1 ]; then
  G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; B=$'\033[1m'; D=$'\033[2m'; Z=$'\033[0m'
else
  G=""; Y=""; R=""; B=""; D=""; Z=""
fi
pass() { printf "  ${G}PASS${Z}  %s\n" "$1"; }
warn() { printf "  ${Y}WARN${Z}  %s\n" "$1"; }
fail() { printf "  ${R}FAIL${Z}  %s\n" "$1"; }
note() { printf "        ${D}%s${Z}\n" "$1"; }
hdr()  { printf "\n${B}%s${Z}\n" "$1"; }

command -v gh >/dev/null 2>&1 || { echo "merge-check: needs the GitHub CLI (gh)." >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "merge-check: gh is not authenticated (run: gh auth login)." >&2; exit 1; }

# --- CI checks summary for a PR ---------------------------------------------
# Echoes one of: PASS / FAIL / PENDING / NONE, plus a human detail on stdout
# line 2. Read with: { read -r ci_state; read -r ci_detail; } < <(ci_summary N)
ci_summary() {
  local pr="$1" out
  out="$(gh pr checks "$pr" 2>/dev/null)"
  if [ -z "$out" ]; then echo "NONE"; echo "no checks reported"; return; fi
  local total fails pends
  total=$(printf '%s\n' "$out" | grep -c $'\t' )
  fails=$(printf '%s\n' "$out" | grep -ciE $'\t(fail|failure|error|cancelled)\t' )
  pends=$(printf '%s\n' "$out" | grep -ciE $'\t(pending|in_progress|queued|expected)\t' )
  if   [ "$fails" -gt 0 ]; then echo "FAIL";    echo "${fails}/${total} check(s) failing"
  elif [ "$pends" -gt 0 ]; then echo "PENDING"; echo "${pends}/${total} check(s) still running"
  else echo "PASS"; echo "${total} check(s) passing"; fi
}

# --- local build + unit tests against the current checkout ------------------
build_and_test() {
  local pr="$1"
  mkdir -p _temp
  local log="_temp/merge-check-pr${pr}.log"
  : > "$log"

  note "compiling (Debug) + Rust dylib via ./run.sh build  →  $log"
  if ! ./run.sh build >>"$log" 2>&1; then
    fail "compile failed"
    tail -n 12 "$log" | sed 's/^/        /'
    return 1
  fi
  pass "compiles (Debug)"

  note "running Scripts/security_scan.sh ..."
  if bash Scripts/security_scan.sh >>"$log" 2>&1; then
    pass "security_scan.sh"
  else
    fail "security_scan.sh failed (see $log)"
    return 1
  fi

  note "running unit tests (OlmaTests) — a few minutes; UI tests excluded (need an interactive session) ..."
  # Disable code signing for the test build (mirrors run.sh): the test targets
  # use automatic signing and otherwise demand a "Mac Development" cert that a
  # CI/dev keychain may not hold. Unit tests run fine unsigned locally.
  if xcodebuild test \
        -scheme Olma -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath build -clonedSourcePackagesDirPath SourcePackages \
        -skipPackagePluginValidation -skipMacroValidation \
        -only-testing:OlmaTests \
        CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO >>"$log" 2>&1; then
    pass "unit tests passed — $(test_count_summary "$log")"
    return 0
  else
    fail "unit tests FAILED — $(test_count_summary "$log")"
    grep -E 'error:| failed| failing|✗' "$log" | tail -n 12 | sed 's/^/        /'
    return 1
  fi
}

# Human count from a test log. Xcode 16 dropped the classic "Executed N tests"
# line, so count per-case result lines; fall back to the old line, then generic.
test_count_summary() {
  local log="$1" npass nfail
  npass=$(grep -cE 'Test case .* passed' "$log")
  nfail=$(grep -cE 'Test case .* failed' "$log")
  if [ "$npass" -gt 0 ] || [ "$nfail" -gt 0 ]; then
    echo "${npass} passed, ${nfail} failed"
  else
    grep -E 'Executed [0-9]+ test' "$log" | tail -n1 | sed 's/^[[:space:]]*//' | grep . || echo "see $log"
  fi
}

# --- all open PRs: GitHub status table only ---------------------------------
all_prs() {
  printf "${B}Olma merge-check${Z}  ${D}— open PRs (GitHub status only)${Z}\n"
  local rows; rows="$(gh pr list --state open --json number,title -q '.[] | [.number, .title] | @tsv' 2>/dev/null)"
  if [ -z "$rows" ]; then printf "\n  No open PRs.\n"; return; fi
  printf '\n'
  while IFS=$'\t' read -r num title; do
    [ -z "$num" ] && continue
    local ci_state ci_detail merge
    { read -r ci_state; read -r ci_detail; } < <(ci_summary "$num")
    merge="$(gh pr view "$num" --json mergeable -q '.mergeable' 2>/dev/null)"
    local mark="$Y"; [ "$ci_state" = PASS ] && [ "$merge" = MERGEABLE ] && mark="$G"
    [ "$ci_state" = FAIL ] || [ "$merge" = CONFLICTING ] && mark="$R"
    printf "  ${mark}PR #%-3s${Z}  CI:%-7s merge:%-12s ${D}%s${Z}\n" \
      "$num" "$ci_state" "${merge:-?}" "${title:0:54}"
  done <<< "$rows"
  printf "\n  ${D}Run  Scripts/merge-check.sh <PR#>  to build + unit-test a PR locally.${Z}\n"
}

# --- one PR: full verdict ---------------------------------------------------
single_pr() {
  local pr="$1" do_build="$2"
  local title head merge mergestate review
  IFS=$'\t' read -r title head merge mergestate review < <(
    gh pr view "$pr" \
      --json title,headRefName,mergeable,mergeStateStatus,reviewDecision \
      -q '[.title, .headRefName, .mergeable, .mergeStateStatus, (.reviewDecision // "")] | @tsv' 2>/dev/null
  )
  [ -z "${title:-}" ] && { echo "merge-check: could not fetch PR #$pr." >&2; exit 1; }

  printf "${B}Olma merge-check${Z}  ${D}— PR #%s${Z}\n  %s\n" "$pr" "$title"
  local blockers=0 deferred_build=0

  hdr "GitHub"
  local ci_state ci_detail
  { read -r ci_state; read -r ci_detail; } < <(ci_summary "$pr")
  case "$ci_state" in
    PASS)    pass "CI: $ci_detail" ;;
    FAIL)    fail "CI: $ci_detail"; blockers=$((blockers+1)) ;;
    PENDING) warn "CI: $ci_detail" ;;
    *)       warn "CI: $ci_detail" ;;
  esac

  case "$merge" in
    MERGEABLE)   pass "mergeable: $merge${mergestate:+ ($mergestate)}" ;;
    CONFLICTING) fail "mergeable: $merge — resolve conflicts with main"; blockers=$((blockers+1)) ;;
    *)           warn "mergeable: ${merge:-UNKNOWN} — GitHub still computing; re-run shortly" ;;
  esac

  case "$review" in
    APPROVED)          pass "review: approved" ;;
    CHANGES_REQUESTED) fail "review: changes requested"; blockers=$((blockers+1)) ;;
    *)                 warn "review: none submitted" ;;
  esac

  hdr "Local build & tests"
  if [ "$do_build" = false ]; then
    warn "skipped (--no-build)"; deferred_build=1
  else
    local cur; cur="$(git rev-parse --abbrev-ref HEAD 2>/dev/null)"
    if [ "$cur" != "$head" ]; then
      warn "skipped — you're on '$cur', PR #$pr is branch '$head'"
      note "check it out first:  git fetch origin $head && git switch $head && git pull"
      deferred_build=1
    else
      local dirty; dirty=$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')
      [ "$dirty" -gt 0 ] && note "note: $dirty uncommitted file(s) — building your working tree, not exactly the pushed commit"
      if ! build_and_test "$pr"; then blockers=$((blockers+1)); fi
    fi
  fi

  hdr "Verdict"
  if [ "$blockers" -gt 0 ]; then
    printf "  ${R}NOT READY${Z} — %s blocker(s) above.\n" "$blockers"
    exit 1
  elif [ "$deferred_build" -eq 1 ]; then
    printf "  ${Y}READY on GitHub, build UNVERIFIED${Z} — check out '%s' and re-run to build+test locally.\n" "$head"
    exit 0
  else
    printf "  ${G}READY to merge${Z} — GitHub clean and local build + unit tests pass.\n"
    exit 0
  fi
}

# --- arg parsing ------------------------------------------------------------
PR=""; DO_BUILD=true
for arg in "$@"; do
  case "$arg" in
    --no-build) DO_BUILD=false ;;
    -h|--help)  sed -n '2,/^set /{/^set /d; s/^#\{0,1\} \{0,1\}//; p;}' "$0"; exit 0 ;;
    [0-9]*)     PR="$arg" ;;
    *)          echo "merge-check: unknown argument '$arg' (try --help)" >&2; exit 1 ;;
  esac
done

if [ -z "$PR" ]; then all_prs; else single_pr "$PR" "$DO_BUILD"; fi
