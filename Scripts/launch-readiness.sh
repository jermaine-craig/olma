#!/usr/bin/env bash
#
# launch-readiness.sh — a read-only snapshot of Olma's launch gates.
#
# Replaces the hand-maintained "Status as of <date>" table in
# docs/release_hardening.md, which drifts. Everything here is computed from the
# tree on each run, so it can't go stale. Safe to run anytime: it only reads
# files and runs the (read-only) security scan. No build, no network.
#
# Usage:  Scripts/launch-readiness.sh
#
# Markers:  PASS = ready   WARN = expected-open pre-launch / needs a human call
#           FAIL = a real blocker that should be fixed before shipping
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

BLOCKERS=0
bump() { BLOCKERS=$((BLOCKERS + 1)); }

printf "${B}Olma launch readiness${Z}  ${D}(%s)${Z}\n" "$(git rev-parse --short HEAD 2>/dev/null || echo '?')"

# --- 1. signing / distribution posture --------------------------------------
hdr "Signing & distribution"

debug_ent="$(awk '/Debug/{d=1} d&&/CODE_SIGN_ENTITLEMENTS/{print $3; exit}' Olma.xcodeproj/project.pbxproj 2>/dev/null | tr -d ';')"
ent_file="$(grep -m1 'CODE_SIGN_ENTITLEMENTS' Olma.xcodeproj/project.pbxproj 2>/dev/null | sed 's/.*= //; s/;.*//')"
if [ -n "$ent_file" ] && [ -f "$ent_file" ]; then
  if grep -A1 'app-sandbox' "$ent_file" 2>/dev/null | grep -q '<true/>'; then
    sandbox="on"
  else
    sandbox="off"
  fi
  # v1 decision: ship unsandboxed Developer ID + notarised (see
  # memory project_olma_v1_unsandboxed). Sandbox-off is the expected v1 state.
  if [ "$sandbox" = "off" ]; then
    pass "active entitlements: ${ent_file} (sandbox OFF — expected for v1 direct distribution)"
  else
    warn "active entitlements: ${ent_file} (sandbox ON — v1 plan is unsandboxed; confirm intent)"
  fi
else
  warn "could not resolve CODE_SIGN_ENTITLEMENTS from project.pbxproj"
fi

# Sandbox migration should remain UNwired for the unsandboxed v1. Match a real
# call site — exclude the definition file, whose doc-comment names the method.
if grep -rn 'SandboxContainerMigration.runIfNeeded' Olma --include='*.swift' 2>/dev/null \
     | grep -v 'Olma/Utils/SandboxContainerMigration.swift' | grep -q .; then
  warn "SandboxContainerMigration.runIfNeeded() IS wired — only correct if shipping sandboxed"
else
  pass "sandbox container migration not wired (correct for unsandboxed v1)"
fi

# --- 2. release artefact + auto-update feed ---------------------------------
hdr "Release & auto-update"

rel_count=$(ls site/public/releases/*.zip 2>/dev/null | wc -l | tr -d ' ')
if [ "$rel_count" -gt 0 ]; then
  pass "hosted release artefact(s): ${rel_count} in site/public/releases/"
else
  warn "no notarised release zip in site/public/releases/ — none cut yet"
  note "blocker for shipping; run ./bundle.sh then host + appcast it"
fi

if [ -f site/public/appcast.xml ]; then
  # Anchor to start-of-line so `<item>` mentioned inside the XML comment block
  # (with backticks, mid-line) isn't miscounted as a real release element.
  item_count=$(grep -cE '^[[:space:]]*<item>' site/public/appcast.xml 2>/dev/null)
  if [ "$item_count" -gt 0 ]; then
    pass "appcast has ${item_count} release item(s)"
  else
    warn "appcast.xml is an empty channel (Sparkle reads as 'up to date' — fine until v1 ships)"
  fi
else
  fail "site/public/appcast.xml missing"; bump
fi

# --- 3. code hygiene & gates ------------------------------------------------
hdr "Code gates"

if bash Scripts/security_scan.sh >/dev/null 2>&1; then
  pass "Scripts/security_scan.sh"
else
  fail "Scripts/security_scan.sh — see output of: bash Scripts/security_scan.sh"; bump
fi

cloud_refs=$(grep -rn 'openai-whisper\|OpenAIWhisperEngine' Olma --include='*.swift' 2>/dev/null | wc -l | tr -d ' ')
if [ "$cloud_refs" -eq 0 ]; then
  pass "no cloud transcription references (all local)"
else
  fail "found ${cloud_refs} cloud transcription reference(s) — transcription should be local-only"; bump
fi

model_names=$(grep -rln 'gpt-4\|gpt-5\|claude-[0-9]\|whisper-1' Olma --include='*.swift' 2>/dev/null | wc -l | tr -d ' ')
if [ "$model_names" -eq 0 ]; then
  pass "no cloud model-name strings in app sources"
else
  warn "${model_names} file(s) still name a cloud model (gpt/claude/whisper-1) — likely stale"
fi

todo_count=$(grep -rn 'TODO\|FIXME' Olma --include='*.swift' 2>/dev/null | wc -l | tr -d ' ')
note "open TODO/FIXME in Olma/: ${todo_count}"

# --- 4. working tree --------------------------------------------------------
hdr "Working tree"
branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null)"
dirty=$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')
note "branch: ${branch}   uncommitted files: ${dirty}"

# --- summary ----------------------------------------------------------------
hdr "Summary"
if [ "$BLOCKERS" -eq 0 ]; then
  printf "  ${G}No hard blockers.${Z} Remaining WARNs are go-live ops (cut a notarised release,\n"
  printf "  host the appcast). See docs/qa-checklist.md.\n"
else
  printf "  ${R}%s hard blocker(s) above must be fixed before shipping.${Z}\n" "$BLOCKERS"
fi
exit 0
