#!/bin/zsh
# Olma clean slate — wipe ALL Olma user data so the next launch is seen as a
# brand-new user (full first-run / onboarding). PRESERVES the downloaded voice
# model (~hundreds of MB) so you never re-download it. Safe to run repeatedly.
#
#   Scripts/olma-reset.sh                # confirm, wipe data, AND remove the app
#   Scripts/olma-reset.sh --keep-app     # wipe data only; leave /Applications/Olma.app
#   Scripts/olma-reset.sh -y             # skip the confirmation prompt
#
# It NEVER touches ~/Library/Application Support/FluidAudio (the speech model).
#
# After a full wipe: reinstall (./bundle.sh or the DMG) and launch.
# After --keep-app:  just launch /Applications/Olma.app — onboarding runs again.

set -uo pipefail

BUNDLE_ID="com.othershapes.olma"
LEGACY_ID="com.kwanda.Olma"          # app migrates from this on launch — must clear too
MODEL_DIR="$HOME/Library/Application Support/FluidAudio"   # PRESERVED

REMOVE_APP=1
ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    -y|--yes)    ASSUME_YES=1 ;;
    --keep-app)  REMOVE_APP=0 ;;
    -h|--help)   sed -n '2,16p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg (try --help)"; exit 2 ;;
  esac
done

model_size="$(du -sh "$MODEL_DIR" 2>/dev/null | cut -f1)"; : "${model_size:=absent}"

echo "This permanently deletes ALL Olma data so the next launch looks like a NEW user:"
echo "  • App         : $([ $REMOVE_APP -eq 1 ] && echo '/Applications/Olma.app  (REMOVED)' || echo 'kept (--keep-app)')"
echo "  • Recordings  : ~/Library/Application Support/$BUNDLE_ID  (recordings.sqlite, stats, modes, settings)"
echo "  • Preferences : ~/Library/Preferences/$BUNDLE_ID.plist"
echo "  • Caches      : ~/Library/{Caches,HTTPStorages,WebKit,Saved Application State,Containers}/$BUNDLE_ID*"
echo "  • Keychain    : email, plus licence and trial entries left by older paid builds  ($BUNDLE_ID + legacy $LEGACY_ID)"
echo "  • Legacy data : $LEGACY_ID (defensive — app re-imports it otherwise)"
echo "  • Permissions : resets mic + accessibility so onboarding re-prompts (tccutil)"
echo
echo "PRESERVED (NOT deleted): $MODEL_DIR  ($model_size — the voice model)"
echo

if [ $ASSUME_YES -ne 1 ]; then
  printf "Type 'yes' to proceed: "
  read -r reply
  [ "$reply" = "yes" ] || { echo "Aborted — nothing deleted."; exit 1; }
fi

# Safety: never let the loop below target the model directory.
[ "$MODEL_DIR" = "$HOME/Library/Application Support/$BUNDLE_ID" ] && { echo "refusing: model path collides with data path"; exit 1; }

# 1. Quit Olma so it can't re-persist on exit.
osascript -e 'tell application "Olma" to quit' >/dev/null 2>&1 || true
killall Olma >/dev/null 2>&1 || true
sleep 1

# 2. Remove the app bundle (unless --keep-app).
if [ $REMOVE_APP -eq 1 ]; then
  rm -rf "/Applications/Olma.app" 2>/dev/null \
    || echo "  ! couldn't remove /Applications/Olma.app — run: sudo rm -rf /Applications/Olma.app"
fi

# 3. Delete on-disk data for BOTH bundle ids (the FluidAudio model dir is never named here).
for id in "$BUNDLE_ID" "$LEGACY_ID"; do
  rm -rf "$HOME/Library/Application Support/$id"
  rm -f  "$HOME/Library/Preferences/$id.plist"
  rm -rf "$HOME/Library/Caches/$id"
  rm -rf "$HOME/Library/HTTPStorages/$id"
  rm -rf "$HOME/Library/WebKit/$id"
  rm -rf "$HOME/Library/Saved Application State/$id.savedState"
  rm -rf "$HOME/Library/Containers/$id"
done

# 4. Clear the UserDefaults cache for both ids.
for id in "$BUNDLE_ID" "$LEGACY_ID"; do
  defaults delete "$id" >/dev/null 2>&1 || true
done
killall cfprefsd >/dev/null 2>&1 || true

# 5. Delete Keychain entries (including licence + trial from older paid builds). Loops until none remain.
for id in "$BUNDLE_ID" "$LEGACY_ID"; do
  while security delete-generic-password -s "$id" >/dev/null 2>&1; do :; done
done

# 6. Reset privacy permissions so the first-run flow asks for them again.
tccutil reset All "$BUNDLE_ID" >/dev/null 2>&1 || true

echo
echo "✓ Olma wiped clean — voice model preserved ($MODEL_DIR)."
if [ $REMOVE_APP -eq 1 ]; then
  echo "  Reinstall (./bundle.sh or the DMG), launch, and you'll get the full new-user flow."
else
  echo "  Launch /Applications/Olma.app and you'll get the full new-user flow."
fi
