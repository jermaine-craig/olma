"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  type AppId,
  type Beat,
  type PillState,
  type Pt,
  TARGETS,
  TIMELINE,
  TOTAL_MS,
} from "./scene-config";

// The fully-derived picture of the scene at a moment in time. Everything the
// renderer needs is here — nothing reads the clock directly.
export type SceneState = {
  cursor: Pt;
  clicking: boolean;
  focusedApp: AppId | null;
  pill: PillState;
  pillMode: string;
  pillHint?: string;
  revealed: Record<AppId, boolean>;
  flash: Record<AppId, number>; // 0..1 insert-highlight on the just-pasted text
};

const easeInOut = (p: number) => (p < 0.5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2);
const easeOut = (p: number) => 1 - Math.pow(1 - p, 3);
const lerp = (a: Pt, b: Pt, t: number): Pt => ({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });

// Pure: the scene state for a given elapsed time. No randomness, no clock — so
// the scrubber can land on any millisecond and get exactly the right frame.
export function computeState(beats: Beat[], elapsed: number): SceneState {
  let t = 0;
  let anchor: Pt = TARGETS.rest; // cursor resting point (last completed move)
  let cursor: Pt | null = null; // set only during an active move
  let clicking = false;
  let focusedApp: AppId | null = null;
  let pill: PillState = "hidden";
  let pillMode = "Default";
  let pillHint: string | undefined;
  const revealed: Record<AppId, boolean> = { gmail: false, slack: false, notes: false };
  const flash: Record<AppId, number> = { gmail: 0, slack: 0, notes: 0 };

  for (const beat of beats) {
    const start = t;
    const end = t + beat.dur;
    const active = elapsed >= start && elapsed < end;
    const past = elapsed >= end;
    const p = beat.dur > 0 ? Math.min(1, Math.max(0, (elapsed - start) / beat.dur)) : 1;

    switch (beat.kind) {
      case "focus":
        if (active || past) focusedApp = beat.app;
        break;
      case "cursorTo": {
        const to = TARGETS[beat.target] ?? anchor;
        if (active) cursor = lerp(anchor, to, easeInOut(p));
        if (past) anchor = to;
        break;
      }
      case "click":
        if (active) clicking = p < 0.5; // quick press dip
        break;
      case "pill":
        if (active || past) {
          pill = beat.state;
          if (beat.mode) pillMode = beat.mode;
          pillHint = active ? beat.hint : undefined;
        }
        break;
      case "type":
        if (active || past) {
          revealed[beat.app] = true;
          if (beat.pill) pill = beat.pill;
        }
        if (active) flash[beat.app] = 1 - easeOut(p); // bright at paste, fades crisp
        break;
      case "wait":
        break;
    }
    t = end;
  }

  return {
    cursor: cursor ?? anchor,
    clicking,
    focusedApp,
    pill,
    pillMode,
    pillHint,
    revealed,
    flash,
  };
}

export type TimelineController = {
  elapsed: number;
  total: number;
  playing: boolean;
  loop: boolean;
  speed: number;
  state: SceneState;
  beats: Beat[];
  play: () => void;
  pause: () => void;
  toggle: () => void;
  restart: () => void;
  seek: (ms: number) => void;
  setLoop: (v: boolean) => void;
  setSpeed: (v: number) => void;
};

export function useTimeline(opts?: {
  autoplay?: boolean;
  loop?: boolean;
  startMs?: number;
  // When provided, the audio element is the master clock: the visual elapsed is
  // read from `audio.currentTime` every frame, so voice and visuals never drift.
  audioRef?: React.RefObject<HTMLAudioElement | null>;
  audioEnabled?: boolean;
}): TimelineController {
  const beats = TIMELINE;
  const total = TOTAL_MS;
  const audioRef = opts?.audioRef;
  const audioEnabled = opts?.audioEnabled ?? false;
  const [elapsed, setElapsed] = useState(Math.min(TOTAL_MS, Math.max(0, opts?.startMs ?? 0)));
  const [playing, setPlaying] = useState(opts?.autoplay ?? true);
  const [loop, setLoop] = useState(opts?.loop ?? false);
  const [speed, setSpeed] = useState(1);

  const rafRef = useRef<number>(0);
  const lastRef = useRef<number | null>(null);
  const loopRef = useRef(loop);
  const speedRef = useRef(speed);
  loopRef.current = loop;
  speedRef.current = speed;

  // Keep the audio's playback rate in step with the speed control.
  useEffect(() => {
    if (audioEnabled && audioRef?.current) audioRef.current.playbackRate = speed;
  }, [speed, audioEnabled, audioRef]);

  useEffect(() => {
    if (!playing) {
      lastRef.current = null;
      return;
    }
    const tick = (now: number) => {
      const audio = audioEnabled ? (audioRef?.current ?? null) : null;
      if (audio) {
        // Audio is the source of truth, but `audio.currentTime` updates in coarse,
        // uneven steps — reading it raw makes anything time-driven (the cursor)
        // jitter. So advance smoothly on the wall clock and gently pull toward the
        // audio time, snapping only on big jumps (seek / loop). Locked, but smooth.
        const audioMs = audio.currentTime * 1000;
        if (audio.ended || audioMs >= total) {
          if (loopRef.current) {
            audio.currentTime = 0;
            void audio.play();
            lastRef.current = now;
            setElapsed(0);
          } else {
            setElapsed(total);
            setPlaying(false);
            return;
          }
        } else {
          const last = lastRef.current;
          lastRef.current = now;
          setElapsed((prev) => {
            if (last == null) return audioMs; // first frame / post-seek: lock on
            const dt = (now - last) * speedRef.current;
            const next = prev + dt;
            const drift = audioMs - next;
            if (Math.abs(drift) > 200) return audioMs; // seek / stall / loop → snap
            return next + drift * 0.1; // small drift → ease back in step
          });
        }
      } else {
        const last = lastRef.current;
        lastRef.current = now;
        if (last != null) {
          const dt = (now - last) * speedRef.current;
          setElapsed((prev) => {
            const next = prev + dt;
            if (next >= total) {
              if (loopRef.current) return next % total;
              setPlaying(false);
              return total;
            }
            return next;
          });
        }
      }
      rafRef.current = requestAnimationFrame(tick);
    };
    rafRef.current = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(rafRef.current);
  }, [playing, total, audioEnabled, audioRef]);

  const play = useCallback(() => {
    setElapsed((e) => (e >= total ? 0 : e));
    if (audioEnabled && audioRef?.current) {
      if (audioRef.current.currentTime * 1000 >= total - 1) audioRef.current.currentTime = 0;
      void audioRef.current.play();
    }
    lastRef.current = null;
    setPlaying(true);
  }, [total, audioEnabled, audioRef]);
  const pause = useCallback(() => {
    if (audioEnabled && audioRef?.current) audioRef.current.pause();
    setPlaying(false);
  }, [audioEnabled, audioRef]);
  const toggle = useCallback(() => {
    if (playing) pause();
    else play();
  }, [playing, play, pause]);
  const restart = useCallback(() => {
    if (audioEnabled && audioRef?.current) {
      audioRef.current.currentTime = 0;
      void audioRef.current.play();
    }
    lastRef.current = null;
    setElapsed(0);
    setPlaying(true);
  }, [audioEnabled, audioRef]);
  const seek = useCallback(
    (ms: number) => {
      const clamped = Math.min(total, Math.max(0, ms));
      if (audioEnabled && audioRef?.current) audioRef.current.currentTime = clamped / 1000;
      lastRef.current = null;
      setElapsed(clamped);
    },
    [total, audioEnabled, audioRef]
  );

  const state = useMemo(() => computeState(beats, elapsed), [beats, elapsed]);

  return {
    elapsed,
    total,
    playing,
    loop,
    speed,
    state,
    beats,
    play,
    pause,
    toggle,
    restart,
    seek,
    setLoop,
    setSpeed,
  };
}
