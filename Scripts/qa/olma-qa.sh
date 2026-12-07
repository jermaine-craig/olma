#!/usr/bin/env bash
#
# Phase 3 — computer-use QA driver for Olma.
#
# Builds, launches a staged copy, drives the real app with synthetic input, and
# captures evidence (screenshots + accessibility tree) for an agent to judge.
# This is the exploratory tier: it drives the live app the way a human would and
# an LLM reads the screenshots to decide pass/fail. See olma-qa-runner.md.
#
# Olma is a menu-bar app: there is no main window until you open one, and the
# recording pill is a borderless panel near the cursor. The app is staged to
# $TMPDIR (like run.sh) so launching it doesn't trip the Documents-folder
# privacy prompt just because the repo lives under ~/Documents.
#
# PREREQUISITES for a full run (one-time, manual):
#   - Grant the *terminal/agent* process Screen Recording (for screencapture)
#     and Accessibility (to post synthetic keystrokes) in System Settings.
#   - Grant the staged Olma Microphone + Accessibility on first launch.
#   - For scenarios that need real transcription, install the audio-injection
#     tooling once: `Scripts/qa/olma-qa.sh audio-setup`. This brings in
#     SwitchAudioSource (CLI) and BlackHole (a virtual audio device). The app's
#     audio path is deliberately NOT modified for testing (it's latency-
#     sensitive), so injection stays fully external: a synthesised .wav is
#     played into BlackHole, which the app reads as its microphone.
#
# Usage:
#   Scripts/qa/olma-qa.sh build
#   Scripts/qa/olma-qa.sh launch
#   Scripts/qa/olma-qa.sh main                 # open the main window (reopen)
#   Scripts/qa/olma-qa.sh record               # tap the record hotkey (⌥S)
#   Scripts/qa/olma-qa.sh key '<applescript>'  # raw System Events command
#   Scripts/qa/olma-qa.sh type "hello there"   # human-paced typing
#   Scripts/qa/olma-qa.sh shot <name>          # screenshot → /tmp/olma-qa/<name>.png
#   Scripts/qa/olma-qa.sh ax                    # dump the accessibility tree
#   Scripts/qa/olma-qa.sh pause <seconds>
#   Scripts/qa/olma-qa.sh quit
#
# Audio injection (speech scenarios):
#   Scripts/qa/olma-qa.sh audio-setup            # install SwitchAudioSource + BlackHole
#   Scripts/qa/olma-qa.sh audio-check            # report audio-injection readiness
#   Scripts/qa/olma-qa.sh say-fixture "hello world" [out.wav]   # synth a known phrase
#   Scripts/qa/olma-qa.sh feed <wav>             # play a wav into the mic via BlackHole
#   Scripts/qa/olma-qa.sh dictate <wav>          # record → feed → record (one shot)

set -u
PROJ="$(cd "$(dirname "$0")/../.." && pwd)"
APP_BUILT="$PROJ/build/Build/Products/Debug/Olma.app"
STAGE_ROOT="${TMPDIR:-/tmp}/OlmaQAApp"
APP="$STAGE_ROOT/Olma.app"
QA="/tmp/olma-qa"; mkdir -p "$QA"

cmd="${1:-}"; [ $# -gt 0 ] && shift

quit_olma() { osascript -e 'tell application "Olma" to quit' >/dev/null 2>&1; pkill -x Olma >/dev/null 2>&1; sleep 0.6; }

# Bounds of Olma's frontmost window via the accessibility API. The borderless
# pill may not be reported as window 1; falls back to empty so `shot` can decide.
win_bounds() {
  osascript -e 'tell application "System Events" to tell process "Olma"
    try
      set p to position of window 1
      set s to size of window 1
      return ((item 1 of p) as text) & "," & ((item 2 of p) as text) & "," & ((item 1 of s) as text) & "," & ((item 2 of s) as text)
    on error
      return ""
    end try
  end tell' 2>/dev/null
}

stage() {
  rm -rf "$STAGE_ROOT"; mkdir -p "$STAGE_ROOT"
  ditto "$APP_BUILT" "$APP"
  xattr -d com.apple.quarantine "$APP" 2>/dev/null || true
}

case "$cmd" in
  build)
    quit_olma
    if "$PROJ/run.sh" build >/tmp/olma-qa-build.log 2>&1; then
      echo "built: $APP_BUILT"
    else
      echo "BUILD FAILED — see /tmp/olma-qa-build.log"
      grep -E "error:" /tmp/olma-qa-build.log | grep -v warning: | head
      exit 1
    fi
    ;;
  launch)
    [ -d "$APP_BUILT" ] || { echo "not built yet — run: olma-qa.sh build"; exit 1; }
    stage
    # Run the staged binary DIRECTLY rather than `open "$APP"`. Several bundles
    # share the id com.othershapes.olma (/Applications + Debug + Release), and
    # `open` can launch a *different* registered copy — so the driver could end
    # up testing a build other than the one under test. Executing the staged
    # Mach-O guarantees we run exactly what we staged (run.sh does the same).
    "$APP/Contents/MacOS/Olma" >/tmp/olma-qa-app.log 2>&1 &
    sleep 2.5
    if pgrep -x Olma >/dev/null; then
      echo "launched (pid $(pgrep -x Olma | head -1)) from staged bundle; menu-bar app — use 'main' to open a window"
    else
      echo "LAUNCH FAILED — see /tmp/olma-qa-app.log"; exit 1
    fi
    ;;
  main)
    # Reopen triggers applicationShouldHandleReopen → show the main window.
    open "$APP"; sleep 1.0
    osascript -e 'tell application "Olma" to activate' >/dev/null 2>&1
    echo "window=$(win_bounds)"
    ;;
  record)
    # Tap the live toggle-record hotkey. Reads the user's CONFIGURED shortcut from
    # the app defaults (KeyboardShortcuts_toggleRecord) so it keeps working after a
    # rebind — the old hardcoded ⌥S silently no-ops once the shortcut changes.
    # Override with OLMA_QA_RECORD_KEY (+ OLMA_QA_RECORD_MODS); falls back to ⌥S.
    # The global hotkey monitor catches it system-wide, so Olma needn't be frontmost.
    spec="$(python3 - <<'PY'
import json, os, subprocess
def emit(ch, mods): print(ch + "|" + mods)
k = os.environ.get("OLMA_QA_RECORD_KEY")
if k:
    emit(k, os.environ.get("OLMA_QA_RECORD_MODS") or "option down")
else:
    KC = {0:"a",1:"s",2:"d",3:"f",4:"h",5:"g",6:"z",7:"x",8:"c",9:"v",11:"b",
          12:"q",13:"w",14:"e",15:"r",16:"y",17:"t",31:"o",32:"u",34:"i",35:"p",
          37:"l",38:"j",40:"k",45:"n",46:"m",18:"1",19:"2",20:"3",21:"4",23:"5",
          22:"6",26:"7",28:"8",25:"9",29:"0"}
    ch = None; mods = []
    try:
        raw = subprocess.check_output(
            ["defaults","read","com.othershapes.olma","KeyboardShortcuts_toggleRecord"],
            stderr=subprocess.DEVNULL).decode()
        d = json.loads(raw)
        ch = KC.get(d.get("carbonKeyCode"))
        cm = d.get("carbonModifiers", 0) or 0
        if cm & 256:  mods.append("command down")
        if cm & 512:  mods.append("shift down")
        if cm & 2048: mods.append("option down")
        if cm & 4096: mods.append("control down")
    except Exception:
        pass
    emit(ch, ", ".join(mods)) if (ch and mods) else emit("s", "option down")
PY
)"
    ch="${spec%%|*}"; mods="${spec#*|}"
    osascript -e "tell application \"System Events\" to keystroke \"$ch\" using {$mods}" 2>&1
    sleep 0.4
    ;;
  key)
    osascript -e 'tell application "Olma" to activate' >/dev/null 2>&1
    osascript -e "tell application \"System Events\" to tell process \"Olma\" to $*" 2>&1
    sleep 0.4
    ;;
  click)
    # Click at a global screen coordinate (points). More robust than AX
    # `click button N`, whose indices shift when the pane's button set changes.
    # Read element positions with: olma-qa.sh ax-geometry
    x="${1:?usage: click <x> <y>}"; y="${2:?usage: click <x> <y>}"
    command -v cliclick >/dev/null || { echo "cliclick missing — brew install cliclick"; exit 1; }
    osascript -e 'tell application "Olma" to activate' >/dev/null 2>&1
    cliclick "c:$x,$y"
    sleep 0.4
    ;;
  ax-geometry)
    osascript -e 'tell application "System Events" to tell process "Olma" to get {position, size} of every button of group 1 of window 1' 2>&1
    ;;
  type)
    osascript -e 'tell application "Olma" to activate' >/dev/null 2>&1
    text="$1"
    for (( i=0; i<${#text}; i++ )); do
      ch="${text:$i:1}"
      if [ "$ch" = '"' ] || [ "$ch" = '\' ]; then ch="\\$ch"; fi
      osascript -e "tell application \"System Events\" to keystroke \"$ch\"" >/dev/null 2>&1
      sleep "0.$(printf '%02d' $((RANDOM % 13 + 6)))"
    done
    ;;
  pastebed)
    # Open a FRESH TextEdit document as a paste/dictation target. NEVER reuse the
    # frontmost window — it may be an unsaved file (reusing it once blanked an open
    # credentials file). Always make a new document so nothing else is touched.
    osascript -e 'tell application "TextEdit" to activate' \
              -e 'tell application "TextEdit" to make new document' >/dev/null 2>&1
    sleep 0.4
    echo "opened a fresh TextEdit document as paste target"
    ;;
  shot)
    name="${1:-shot}"
    b="$(win_bounds)"
    if [ -n "$b" ]; then
      screencapture -x -R"$b" "$QA/$name.png" 2>/dev/null && echo "$QA/$name.png  (window $b)"
    else
      # Borderless pill / no reported window — full-screen capture. Note: this
      # captures the whole desktop; review before sharing.
      screencapture -x "$QA/$name.png" 2>/dev/null && echo "$QA/$name.png  (full screen — no Olma window bounds found)"
    fi
    ;;
  ax)
    osascript -e 'tell application "System Events" to tell process "Olma"
      try
        return entire contents of window 1
      on error e
        return "AX error (menu-bar app may have no open window): " & e
      end try
    end tell' 2>&1 | tr "," "\n" | head -150
    ;;
  pause) sleep "${1:-1}" ;;
  quit) quit_olma; echo "quit" ;;

  # --- Audio injection -------------------------------------------------------
  # The bot can't speak, so speech scenarios feed a synthesised .wav into the
  # mic. BlackHole 2ch is a virtual device whose output loops to its input:
  # set both the default input AND output to BlackHole, play the wav, and the
  # app (reading the mic = BlackHole input) hears it. No app code is touched.
  audio-setup)
    command -v brew >/dev/null || { echo "Homebrew required (https://brew.sh)"; exit 1; }
    if ! command -v SwitchAudioSource >/dev/null; then
      echo "Installing switchaudio-osx…"; brew install switchaudio-osx || exit 1
    fi
    if ! SwitchAudioSource -a 2>/dev/null | grep -qi blackhole; then
      echo "Installing BlackHole 2ch (audio driver — macOS will ask for admin approval)…"
      brew install --cask blackhole-2ch \
        || echo "BlackHole needs manual approval — see https://github.com/ExistentialAudio/BlackHole then re-run audio-check"
    fi
    echo "done — verify with: olma-qa.sh audio-check"
    ;;
  audio-check)
    echo "say:               $(command -v say || echo MISSING)"
    echo "afplay:            $(command -v afplay || echo MISSING)"
    if command -v SwitchAudioSource >/dev/null; then
      echo "SwitchAudioSource: $(command -v SwitchAudioSource)"
    else
      echo "SwitchAudioSource: MISSING — run: olma-qa.sh audio-setup"
    fi
    if command -v SwitchAudioSource >/dev/null && SwitchAudioSource -a -t input 2>/dev/null | grep -qi blackhole; then
      echo "BlackHole input:   present — speech scenarios are runnable"
    else
      echo "BlackHole input:   MISSING — run: olma-qa.sh audio-setup"
    fi
    ;;
  say-fixture)
    text="${1:?usage: say-fixture <text> [out.wav]}"
    out="${2:-$QA/fixture.wav}"
    # macOS TTS → a known-phrase WAV. afplay handles whatever format `say` emits.
    if say -o "$out" --file-format=WAVE --data-format=LEI16@16000 "$text" 2>/dev/null \
       || say -o "$out" "$text" 2>/dev/null; then
      echo "$out"
    else
      echo "say failed to synthesise fixture"; exit 1
    fi
    ;;
  feed)
    wav="${1:?usage: feed <wav>}"
    [ -f "$wav" ] || { echo "no such wav: $wav"; exit 1; }
    command -v SwitchAudioSource >/dev/null || { echo "SwitchAudioSource missing — run: olma-qa.sh audio-setup"; exit 1; }
    SwitchAudioSource -a 2>/dev/null | grep -qi blackhole || { echo "BlackHole missing — run: olma-qa.sh audio-setup"; exit 1; }
    bh="$(SwitchAudioSource -a -t input 2>/dev/null | grep -i blackhole | head -1)"
    prev_in="$(SwitchAudioSource -c -t input)"
    prev_out="$(SwitchAudioSource -c -t output)"
    SwitchAudioSource -t input  -s "$bh" >/dev/null 2>&1
    SwitchAudioSource -t output -s "$bh" >/dev/null 2>&1
    afplay "$wav"
    SwitchAudioSource -t input  -s "$prev_in"  >/dev/null 2>&1
    SwitchAudioSource -t output -s "$prev_out" >/dev/null 2>&1
    echo "fed: $wav (via $bh); restored input=$prev_in output=$prev_out"
    ;;
  dictate)
    wav="${1:?usage: dictate <wav>}"
    "$0" record; sleep 0.6
    "$0" feed "$wav"; sleep 0.3
    "$0" record
    echo "dictated: $wav"
    ;;
  dictate-acoustic)
    # No BlackHole/reboot needed: speak the phrase ALOUD through the speakers and
    # let the live mic hear it. Verifies the real mic → engine → output path.
    # Read the transcript afterwards with `pbpaste` (Olma copies even when
    # auto-paste is off). Verified working 2026-06-13.
    text="${1:?usage: dictate-acoustic <text>}"
    osascript -e 'set volume output volume 55' >/dev/null 2>&1
    "$0" record; sleep 1
    say -r 175 "$text"
    sleep 0.8
    "$0" record
    echo "spoke aloud: \"$text\" — read transcript with: sleep 5 && pbpaste"
    ;;

  *)
    echo "usage: olma-qa.sh {build|launch|main|record|key '<applescript>'|type <text>|pastebed|shot <name>|ax|pause <s>|quit"
    echo "                   |audio-setup|audio-check|say-fixture <text> [out]|feed <wav>|dictate <wav>}"
    exit 2
    ;;
esac
