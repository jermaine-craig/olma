# Olma desktop demo film

A code-built fake macOS desktop that screen-records into a SuperWhisper-style
product demo: Gmail / Slack / Notes windows, the dock, and the **real** Olma pill
(`@/components/olma-pill`), with the cursor dictating clean text into each app.

Visit **`/demo`** to preview + tune. Add **`?record=1`** for a clean capture
(no control bar, OS cursor hidden).

## Workflow (visual-first, audio in post)

1. Open `/demo`, press **Play**, and watch. Use the scrubber / `0.25×` speed to
   inspect any beat.
2. To change pacing, edit **`scene-config.ts`** — every beat has a `dur` (ms).
   The control bar tells you which beat you're on and its `dur`. Hot-reloads.
3. The `speakMs` on each `dictate({...})` is the **silent speaking window**.
   Set it to roughly how long the spoken line will run; you'll fill it with
   ElevenLabs audio afterwards. The visual is the clock — record the screen
   first, then lay the voice + any captions under it in your editor.
4. When the pacing feels right, open `/demo?record=1` full-screen and capture
   with QuickTime (or screen recording). Record on a 16:9 display for a 1:1
   fill; the stage is authored at 1920×1080 and scales to fit.

## What lives where

| File | Purpose |
| --- | --- |
| `scene-config.ts` | **The one file you edit.** Window layout, cursor targets, the text that lands in each app, and the beat timeline (pacing). |
| `use-timeline.ts` | Pure `computeState(beats, elapsed)` + the `useTimeline` player. Deterministic, so the scrubber can seek any frame. |
| `desktop-scene.tsx` | Composes wallpaper + windows + dock + pill + cursor; runs the timeline. |
| `mac-window.tsx` | Window chrome (traffic lights, focus state). |
| `apps/{gmail,slack,notes}-window.tsx` | The three app mockups. |
| `field-text.tsx` | The "text lands in a field" primitive (caret + paste flash). |
| `dock.tsx`, `cursor.tsx`, `control-bar.tsx` | Dock, fake pointer, dev transport. |

## Adding another app later

The timeline is config-driven: add a window component, give it a rect in
`WINDOWS`, a cursor anchor in `TARGETS`, copy in `SCRIPT`, then spread one more
`dictate({...})` into `TIMELINE`. No engine changes.

## Notes

- The pill is pinned to its light/cream theme regardless of the visitor's saved
  theme (`LIGHT_TOKENS` in `desktop-scene.tsx`).
- Text **pastes as a full block** with a fading highlight — truthful to how Olma
  actually inserts. Don't "type" it character by character.
- The Notes scene is the French → English finale; the `Français → English` hint
  under the pill is optional (drop the `hint:` in `TIMELINE`).
