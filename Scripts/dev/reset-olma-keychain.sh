#!/usr/bin/env bash
#
# reset-olma-keychain.sh — wipe Olma's local Keychain items on a dev machine.
#
# Why this exists: macOS binds each Keychain item's "no prompt" ACL to the code
# signature that created it. A dev machine accumulates Olma items written by
# differently-signed local builds (ad-hoc run.sh, self-signed "Olma Stable", the
# notarised Developer-ID build in /Applications, plus the legacy com.kwanda.Olma
# bundle id). When one build reads an item another build wrote, macOS shows the
# "Olma wants to use … com.othershapes.olma … Allow / Always Allow" prompt.
#
# This deletes those items so the NEXT build you launch re-creates them cleanly
# under its own signature — no more cross-signature prompts. Real users never hit
# this (a fresh install of the notarised build creates and reads everything under
# one stable identity); it's purely dev-machine hygiene.
#
# Older paid builds also stored a licence key and trial counter here; this
# clears them too. Harmless on a dev machine.
#
# Usage:
#   Scripts/dev/reset-olma-keychain.sh        # confirms, then wipes
#   Scripts/dev/reset-olma-keychain.sh -y     # no confirmation (scripts/CI)
#
set -uo pipefail

SERVICES=(com.othershapes.olma com.kwanda.Olma)

ASSUME_YES=false
for arg in "$@"; do
  case "$arg" in
    -y|--yes) ASSUME_YES=true ;;
    -h|--help) sed -n '2,/^set /{/^set /d; s/^#\{0,1\} \{0,1\}//; p;}' "$0"; exit 0 ;;
    *) echo "reset-olma-keychain: unknown argument '$arg' (try --help)" >&2; exit 1 ;;
  esac
done

# Show what's there now (attributes only — never dumps secret data).
echo "Olma Keychain items currently present:"
found_any=false
for svc in "${SERVICES[@]}"; do
  accts=$(security dump-keychain 2>/dev/null \
    | awk -v s="\"$svc\"" '
        /"acct"<blob>=/ { acct=$0 }
        $0 ~ "\"svce\"<blob>="s { print acct }
      ' \
    | sed -E 's/.*"acct"<blob>="?([^"]*)"?.*/\1/' | sort -u)
  if [ -n "$accts" ]; then
    found_any=true
    echo "  $svc:"
    while IFS= read -r a; do [ -n "$a" ] && echo "    - $a"; done <<< "$accts"
  fi
done
if [ "$found_any" = false ]; then
  echo "  (none) — nothing to reset."
  exit 0
fi

if [ "$ASSUME_YES" != true ]; then
  printf "\nDelete all of the above? [y/N] "
  read -r reply
  case "$reply" in
    y|Y|yes|YES) ;;
    *) echo "Aborted."; exit 0 ;;
  esac
fi

echo
total=0
for svc in "${SERVICES[@]}"; do
  n=0
  # delete-generic-password removes one matching item per call and returns
  # non-zero once none remain — loop until the service is empty.
  while security delete-generic-password -s "$svc" >/dev/null 2>&1; do
    n=$((n + 1))
  done
  total=$((total + n))
  echo "  $svc: removed $n item(s)"
done

echo
echo "Done — removed $total item(s). Launch Olma; it will re-create them under the"
echo "running build's signature. If a prompt still appears, click \"Always Allow\" once."
