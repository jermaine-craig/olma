"use client";

import { useMemo } from "react";
import type { TimelineController } from "./use-timeline";

// Dev-only transport for tuning pacing. Hidden entirely in ?record=1. Lets you
// scrub to any moment, slow the film down to inspect a beat, and read which beat
// you're on (so you know which `dur` to change in scene-config.ts).
export function ControlBar({ tl }: { tl: TimelineController }) {
  const { elapsed, total, playing, loop, speed, beats } = tl;

  // Which beat are we in, and where does it start?
  const { index, beatStart } = useMemo(() => {
    let t = 0;
    for (let i = 0; i < beats.length; i++) {
      if (elapsed < t + beats[i].dur || i === beats.length - 1) return { index: i, beatStart: t };
      t += beats[i].dur;
    }
    return { index: 0, beatStart: 0 };
  }, [beats, elapsed]);

  const beat = beats[index];
  const beatLabel = beat.label ?? beat.kind;

  return (
    <div className="pointer-events-auto fixed bottom-4 left-1/2 z-[9999] w-[min(880px,94vw)] -translate-x-1/2 rounded-2xl border border-white/10 bg-black/80 px-4 py-3 text-white shadow-2xl backdrop-blur-xl">
      <div className="flex items-center gap-3 text-[13px]">
        <button onClick={tl.toggle} className="rounded-md bg-white/15 px-3 py-1 font-medium hover:bg-white/25">
          {playing ? "⏸ Pause" : "▶ Play"}
        </button>
        <button onClick={tl.restart} className="rounded-md bg-white/10 px-3 py-1 hover:bg-white/20">
          ↺ Restart
        </button>

        <input
          type="range"
          min={0}
          max={total}
          step={10}
          value={Math.round(elapsed)}
          onChange={(e) => tl.seek(Number(e.target.value))}
          className="h-1 flex-1 cursor-pointer accent-[#5b8cff]"
        />
        <span className="w-[92px] text-right font-mono text-[12px] text-white/70">
          {(elapsed / 1000).toFixed(1)} / {(total / 1000).toFixed(1)}s
        </span>
      </div>

      <div className="mt-2 flex items-center gap-3 text-[12px] text-white/70">
        <label className="flex items-center gap-1.5">
          <input type="checkbox" checked={loop} onChange={(e) => tl.setLoop(e.target.checked)} />
          loop
        </label>
        <span className="text-white/30">|</span>
        <span>speed</span>
        {[0.25, 0.5, 1].map((s) => (
          <button
            key={s}
            onClick={() => tl.setSpeed(s)}
            className={`rounded px-2 py-[2px] ${speed === s ? "bg-white/25 text-white" : "bg-white/5 hover:bg-white/15"}`}
          >
            {s}×
          </button>
        ))}
        <span className="text-white/30">|</span>
        <span className="font-mono text-white/55">
          beat {index + 1}/{beats.length}
        </span>
        <span className="truncate font-medium text-white/90">{beatLabel}</span>
        <span className="ml-auto font-mono text-white/45">
          {beat.dur}ms · starts {(beatStart / 1000).toFixed(1)}s
        </span>
      </div>
      <div className="mt-1 text-[11px] text-white/35">
        Edit durations in components/demo/scene-config.ts · add ?record=1 for a clean capture
      </div>
    </div>
  );
}
