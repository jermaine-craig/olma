"use client";

import { useEffect, useRef, useState } from "react";
import { flushSync } from "react-dom";
import { OlmaPill } from "@/components/olma-pill";
import { useTimeline } from "./use-timeline";
import { ControlBar } from "./control-bar";
import { Dock } from "./dock";
import { Cursor } from "./cursor";
import { GmailWindow } from "./apps/gmail-window";
import { SlackWindow } from "./apps/slack-window";
import { NotesWindow } from "./apps/notes-window";
import { PILL_POS, STAGE, type AppId } from "./scene-config";

// Stacking: focused window jumps in front; the others keep a stable base order.
const BASE_Z: Record<AppId, number> = { gmail: 10, slack: 11, notes: 12 };
function zFor(app: AppId, focused: AppId | null) {
  return focused === app ? 100 : BASE_Z[app];
}

// Deterministic, speech-like volume-meter level (0–1) as a pure function of
// elapsed time — incommensurate sines look quasi-random but are reproducible,
// so the pill meter renders flicker-free frame to frame.
function meterFor(ms: number): number {
  const t = ms / 1000;
  const n = Math.sin(t * 12.9) * 0.5 + Math.sin(t * 7.1 + 1.3) * 0.32 + Math.sin(t * 23.3 + 0.7) * 0.18;
  return 0.5 + 0.42 * n;
}

export function DesktopScene({
  record = false,
  startMs,
  paused = false,
  frames = false,
  embed = false,
}: {
  record?: boolean;
  startMs?: number;
  paused?: boolean;
  // Deterministic MP4-render mode: audio off, chrome hidden, and a `window` seek
  // hook the offline renderer drives frame by frame (see scripts/render-demo.mjs).
  frames?: boolean;
  // Inline mode: fills its (16:9) parent instead of the viewport, click-to-play,
  // and replays the start overlay when the film ends. Used on the /demo landing.
  embed?: boolean;
}) {
  // Audio is the master clock. It can't autoplay (browser policy), so playback
  // starts from a click: the control bar's Play (tuning), or the start overlay
  // (record / embed). Screenshots (paused) and frame renders run audio-free.
  const audioRef = useRef<HTMLAudioElement>(null);
  const containerRef = useRef<HTMLDivElement>(null);
  const audioEnabled = !paused && !frames;
  const clean = record || frames || embed; // no control bar / chrome
  const tl = useTimeline({ autoplay: false, loop: !clean, startMs, audioRef, audioEnabled });
  const s = tl.state;
  const scale = useFitScale(embed ? containerRef : undefined);

  // In frame-render mode, expose a synchronous seek so the renderer can land on
  // an exact millisecond, commit it, and screenshot a deterministic frame.
  useEffect(() => {
    if (!frames) return;
    const w = window as unknown as { __demoSeek?: (ms: number) => void; __demoTotal?: number };
    w.__demoSeek = (ms) => flushSync(() => tl.seek(ms));
    w.__demoTotal = tl.total;
    return () => {
      delete w.__demoSeek;
      delete w.__demoTotal;
    };
  }, [frames, tl.seek, tl.total]);

  // Play/pause overlay for the audio modes (embed on the site, record for capture).
  // Tuning mode has the full ControlBar instead. The whole scene is the click
  // target: paused/ended shows "Play video"; playing reveals "Pause video" on hover.
  const showControls = audioEnabled && (record || embed);

  return (
    <div
      ref={containerRef}
      className={
        embed ? "absolute inset-0 overflow-hidden bg-black" : "fixed inset-0 z-[9000] overflow-hidden bg-black"
      }
    >
      {/* Deterministic render: CSS transitions/animations run on wall-clock time,
          which flickers when the renderer jumps through video time. Freeze them so
          every frame is exactly the computed state (the meter stays lively because
          it's driven by `meterLevel`, not animation). */}
      {frames ? <style>{`*{transition:none!important;animation:none!important}`}</style> : null}

      {audioEnabled ? (
        <audio ref={audioRef} src="/demo-audio/hugo.mp3" preload="metadata" className="hidden" />
      ) : null}

      {/* the 1920×1080 stage, scaled to fit and centred via absolute + translate
          (grid centering clips an oversized item in some browsers → the cutoff).
          Hidden until measured so it never flashes at full size. */}
      <div
        style={{
          position: "absolute",
          top: "50%",
          left: "50%",
          width: STAGE.width,
          height: STAGE.height,
          transform: `translate(-50%, -50%) scale(${scale})`,
          transformOrigin: "center",
          cursor: "none",
          opacity: scale > 0 ? 1 : 0,
        }}
      >
        <div
          className={`relative h-full w-full overflow-hidden ${embed ? "" : "rounded-[26px]"}`}
          style={{
            backgroundImage: "url(/demo-assets/wallpaper.jpeg)",
            backgroundSize: "cover",
            backgroundPosition: "center",
          }}
        >
          {/* app windows */}
          <GmailWindow
            focused={s.focusedApp === "gmail"}
            z={zFor("gmail", s.focusedApp)}
            revealed={s.revealed.gmail}
            flash={s.flash.gmail}
          />
          <SlackWindow
            focused={s.focusedApp === "slack"}
            z={zFor("slack", s.focusedApp)}
            revealed={s.revealed.slack}
            flash={s.flash.slack}
          />
          <NotesWindow
            focused={s.focusedApp === "notes"}
            z={zFor("notes", s.focusedApp)}
            revealed={s.revealed.notes}
            flash={s.flash.notes}
          />

          {/* floating Olma pill — always the dark mini variant. Outer div owns the
              horizontal centring (same approach as the dock); inner div owns the
              show/hide animation, so the two never fight over `transform`. The
              `dark` class pins dark theme tokens to just this subtree. */}
          <div className="absolute left-1/2 z-[150] -translate-x-1/2" style={{ top: PILL_POS.y }}>
            <div
              className="dark flex flex-col items-center gap-2 transition-[opacity,transform] duration-[320ms] ease-out"
              style={{
                opacity: s.pill === "hidden" ? 0 : 1,
                transform: `translateY(${s.pill === "hidden" ? "-12px" : "0px"}) scale(${s.pill === "hidden" ? 1.04 : 1.16})`,
                transformOrigin: "center top",
              }}
            >
              <OlmaPill
                mini
                state="recording"
                meterLevel={meterFor(tl.elapsed)}
                className="shadow-[0_8px_24px_rgba(10,13,18,0.45)]"
              />
              {s.pillHint ? (
                <span className="rounded-full bg-black/70 px-3 py-[3px] text-[12px] font-medium text-white/90 backdrop-blur">
                  {s.pillHint}
                </span>
              ) : null}
            </div>
          </div>

          {/* dock */}
          <Dock focusedApp={s.focusedApp} />

          {/* fake cursor — drawn last, on top of everything */}
          <Cursor pos={s.cursor} clicking={s.clicking} />
        </div>
      </div>

      {showControls ? (
        <div className="group/ctl absolute inset-0 z-[10000]">
          <button
            type="button"
            onClick={() => (tl.playing ? tl.pause() : tl.play())}
            aria-label={tl.playing ? "Pause video" : "Play video"}
            className={`absolute inset-0 grid place-items-center transition-colors ${
              tl.playing ? "hover:bg-black/15" : "bg-black/15"
            }`}
          >
            <span
              className={`rounded-full bg-black/45 px-7 py-3 text-[15px] font-medium text-white backdrop-blur-md transition-opacity duration-150 ${
                tl.playing ? "opacity-0 group-hover/ctl:opacity-100" : "opacity-100"
              }`}
            >
              {tl.playing ? "Pause video" : "Play video"}
            </span>
          </button>
          <Scrubber
            elapsed={tl.elapsed}
            total={tl.total}
            onSeek={tl.seek}
            className={tl.playing ? "opacity-0 group-hover/ctl:opacity-100" : "opacity-100"}
          />
        </div>
      ) : null}

      {!clean ? <ControlBar tl={tl} /> : null}
    </div>
  );
}

// Draggable seek bar — click or drag anywhere along it to scrub. Stops event
// propagation so it doesn't trigger the play/pause click underneath.
function Scrubber({
  elapsed,
  total,
  onSeek,
  className,
}: {
  elapsed: number;
  total: number;
  onSeek: (ms: number) => void;
  className?: string;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const seekTo = (clientX: number) => {
    const el = ref.current;
    if (!el) return;
    const r = el.getBoundingClientRect();
    const p = Math.min(1, Math.max(0, (clientX - r.left) / r.width));
    onSeek(p * total);
  };
  const pct = total > 0 ? (elapsed / total) * 100 : 0;
  return (
    <div
      ref={ref}
      role="slider"
      aria-label="Seek"
      aria-valuemin={0}
      aria-valuemax={Math.round(total)}
      aria-valuenow={Math.round(elapsed)}
      onClick={(e) => e.stopPropagation()}
      onPointerDown={(e) => {
        e.stopPropagation();
        seekTo(e.clientX);
        try {
          e.currentTarget.setPointerCapture(e.pointerId);
        } catch {
          // pointer capture is best-effort; seeking already happened above
        }
      }}
      onPointerMove={(e) => {
        if (e.buttons !== 1) return;
        e.stopPropagation();
        seekTo(e.clientX);
      }}
      className={`absolute inset-x-4 bottom-3 z-10 cursor-pointer py-2 transition-opacity duration-150 ${className ?? ""}`}
    >
      <div className="relative h-[5px] w-full rounded-full bg-white/25">
        <div className="absolute inset-y-0 left-0 rounded-full bg-white" style={{ width: `${pct}%` }} />
        <div
          className="absolute top-1/2 h-3 w-3 -translate-x-1/2 -translate-y-1/2 rounded-full bg-white"
          style={{ left: `${pct}%` }}
        />
      </div>
    </div>
  );
}

// Scale the 1920×1080 stage to fit the viewport, or a container element when one
// is given (embed mode). Returns 0 until first measured so the stage can stay
// hidden rather than flash at full size.
function useFitScale(containerRef?: React.RefObject<HTMLDivElement | null>) {
  const [scale, setScale] = useState(0);
  useEffect(() => {
    const el = containerRef?.current ?? null;
    const measure = () => {
      const w = el ? el.clientWidth : window.innerWidth;
      const h = el ? el.clientHeight : window.innerHeight;
      setScale(Math.min(w / STAGE.width, h / STAGE.height));
    };
    measure();
    if (el) {
      const ro = new ResizeObserver(measure);
      ro.observe(el);
      return () => ro.disconnect();
    }
    window.addEventListener("resize", measure);
    return () => window.removeEventListener("resize", measure);
  }, [containerRef]);
  return scale;
}
