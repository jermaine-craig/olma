# Olma QA Checklist

An evergreen, build-agnostic checklist. Run before any release (`./bundle.sh`) and
as a smoke test on significant changes (`./run.sh`). Weight time toward §5 (monetization)
and §2 (core flow) — that is where regressions hurt most.

## 1. Launch & onboarding
- [ ] Fresh launch (no prior state) shows onboarding
- [ ] Onboarding completes and lands on the main window
- [ ] Relaunch after onboarding goes straight to the main window
- [ ] Menu-bar status item appears with Language, Mode, Microphone submenus
- [ ] No "Cone" / "Gist" / "Whisper" naming leaks in any visible UI or window title

## 2. Core dictation flow
- [ ] Key-combo hotkey: tap-to-toggle starts and stops recording
- [ ] Single-modifier hotkey: hold-to-record records while held, stops on release
- [ ] Pill overlay appears near the cursor on record, shows transcribe state, dismisses after paste
- [ ] Transcribed text pastes into the focused field (test Notes, Slack, a browser input)
- [ ] Rapid start/stop does not desync the pill or leave a stuck recording
- [ ] Latency: first-word and end-to-end feel unchanged from the previous good build

## 3. Transcription engines
- [ ] Parakeet (FluidAudio) on-device transcribes accurately in the default language
- [ ] Switching language reloads the model without crash or hang
- [ ] BYOK OpenAI Whisper path works when a key is set (reachable from onboarding)
- [ ] Engine swap (on-device <-> BYOK) takes effect without restart

## 4. Post-processing & modes
- [ ] User find/replace pairs apply to output
- [ ] Vocabulary hints clean up known terms
- [ ] Asian autocorrect applies when enabled (and is off when disabled)
- [ ] A rewriting (LLM) mode produces rewritten output
- [ ] Mode picker switches modes and persists across relaunch
- [ ] Custom mode JSON in ~/Documents/Olma/modes/ is loaded and selectable

## 5. Permissions
- [ ] Mic permission prompt on first record; banner clears immediately after grant
- [ ] Accessibility permission requested/handled for paste
- [ ] Permissions refresh on app didBecomeActive (background -> foreground)
- [ ] Denying mic then granting later recovers without restart

## 6. Persistence & storage
- [ ] Recordings save to history and survive relaunch
- [ ] Stats (daily / lifetime) update on the Home dashboard
- [ ] Settings changes persist across relaunch (UserDefaults + Keychain)
- [ ] Normal DB init is clean (no quarantine on a healthy database)

## 7. Updates & release signing (release builds via ./bundle.sh)
- [ ] App is Developer ID signed and notarised: `spctl -a -vv Olma.app` passes
- [ ] First launch from /Applications shows no Gatekeeper / quarantine warning
- [ ] Bundled dylib (libautocorrect_swift) is signed by team 59JLYGV29U (library validation passes)
- [ ] Sparkle update check reaches the appcast feed (queries https://olma.app/appcast.xml)

## 8. Security gates & hygiene
- [ ] `Scripts/security_scan.sh` passes
- [ ] No URLSession.shared / URLSession(configuration:) in Olma/Services or Olma/Engines
- [ ] No raw `print(` outside SecureLogger; no transcription text logged
- [ ] No cloud API keys in UserDefaults (Keychain only)
- [ ] No temporary-exception / cs.disable-* entitlements; no NSAllowsArbitraryLoads in any plist

## 9. Stability
- [ ] No crash across a 10+ recording session
- [ ] No runaway CPU/memory while idle in the menu bar
- [ ] App quits cleanly and relaunches without orphaned processes
