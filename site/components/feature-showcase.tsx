"use client";

import { useEffect, useRef, useState } from "react";
import { cn } from "@/lib/utils";
import { OnDevice } from "@/components/on-device";
import { TextFormatting } from "@/components/text-formatting";
import { ModeToggle } from "@/components/mode-toggle";

// Block 6 — auto-advancing feature showcase. The list on the right drives the
// illustration on the left; it cycles on a timer and on click, pausing on hover.
// The first feature holds the demo video — while it plays, the cycle is held.
const INTERVAL = 5000;
const VIDEO_SRC = "/demo-assets/olma-demo.mp4";

const FEATURES = [
  {
    title: "Works in every app",
    desc: "Dictate into any text field on your Mac, from email and Slack to notes, docs and search bars. If you can type there, you can talk there.",
    // Index 0 is the video — handled specially below.
  },
  {
    title: "Private by default",
    desc: "Your voice is transcribed right on your Mac. No audio is uploaded, nothing is kept on a server, and it keeps working with no connection.",
    art: <OnDevice />,
  },
  {
    title: "Clean text, not a transcript",
    desc: "Olma tidies filler words, false starts and punctuation as you speak, so the words appear ready to send the moment you stop.",
    art: <TextFormatting />,
  },
  {
    title: "A mode for every moment",
    desc: "Switch modes and the same words come out shaped to fit, whether that is a tidy email, a quick note or a casual message.",
    art: <ModeToggle />,
  },
];

export function FeatureShowcase({ className }: { className?: string }) {
  const [active, setActive] = useState(0);
  const [paused, setPaused] = useState(false); // hover
  const [playing, setPlaying] = useState(false); // demo video
  const videoRef = useRef<HTMLVideoElement>(null);

  const held = paused || playing;

  useEffect(() => {
    if (held) return;
    const id = setTimeout(
      () => setActive((a) => (a + 1) % FEATURES.length),
      INTERVAL
    );
    return () => clearTimeout(id);
  }, [active, held]);

  // Leaving the video feature stops playback (and lets the cycle resume).
  useEffect(() => {
    if (active !== 0) videoRef.current?.pause();
  }, [active]);

  return (
    <section
      className={cn(
        "grid grid-cols-1 items-center gap-0 lg:grid-cols-[1.3fr_1fr]",
        className
      )}
      onMouseEnter={() => setPaused(true)}
      onMouseLeave={() => setPaused(false)}
    >
      <style>{`@keyframes olma-fs-fill{from{width:0%}to{width:100%}}`}</style>

      {/* Left — crossfading illustration / video per active feature */}
      <div className="relative aspect-[4/3] w-full overflow-hidden border border-border bg-background">
        {FEATURES.map((f, i) => (
          <div
            key={f.title}
            aria-hidden={i !== active}
            className={cn(
              "absolute inset-0 transition-opacity duration-500",
              i === active ? "opacity-100" : "pointer-events-none opacity-0"
            )}
          >
            {i === 0 ? (
              <>
                <video
                  ref={videoRef}
                  src={`${VIDEO_SRC}#t=0.1`}
                  playsInline
                  preload="metadata"
                  controls={playing}
                  className="h-full w-full bg-black object-cover"
                  onPlay={() => setPlaying(true)}
                  onPause={() => setPlaying(false)}
                  onEnded={() => setPlaying(false)}
                />
                {!playing ? (
                  <button
                    type="button"
                    onClick={() => videoRef.current?.play()}
                    aria-label="Play the demo"
                    className="group absolute inset-0 flex items-center justify-center transition-colors hover:bg-foreground/5"
                  >
                    <span className="flex h-16 w-16 items-center justify-center rounded-full bg-background/90 shadow-card backdrop-blur transition-transform group-hover:scale-105">
                      <PlayGlyph className="ml-1 h-6 w-6 text-foreground" />
                    </span>
                  </button>
                ) : null}
              </>
            ) : (
              f.art
            )}
          </div>
        ))}
      </div>

      {/* Right — the driving list, flush against the image with an inset */}
      <div className="flex flex-col px-6 pt-8 lg:pl-12 lg:pr-10 lg:pt-0">
        <ul className="flex flex-col">
          {FEATURES.map((f, i) => {
            const isActive = i === active;
            return (
              <li key={f.title} className="relative">
                <button
                  type="button"
                  onClick={() => setActive(i)}
                  className="group flex w-full flex-col py-5 text-left"
                >
                  <span
                    className={cn(
                      "font-serif text-[clamp(1.05rem,1.4vw,1.25rem)] font-medium leading-snug transition-colors",
                      isActive
                        ? "text-foreground"
                        : "text-muted-foreground group-hover:text-foreground"
                    )}
                  >
                    {f.title}
                  </span>

                  {/* Description — expands only while active */}
                  <div
                    className={cn(
                      "grid transition-all duration-300",
                      isActive
                        ? "mt-2 grid-rows-[1fr] opacity-100"
                        : "grid-rows-[0fr] opacity-0"
                    )}
                  >
                    <div className="overflow-hidden">
                      <p className="text--paragraph-muted max-w-[42ch]">
                        {f.desc}
                      </p>
                    </div>
                  </div>
                </button>

                {/* The row's hairline doubles as the progress rail — the active
                    item fills it over the interval, freezing on hover or play. */}
                <span
                  aria-hidden="true"
                  className="pointer-events-none absolute inset-x-0 bottom-0 h-px bg-border"
                />
                {isActive ? (
                  <span
                    aria-hidden="true"
                    key={active}
                    className="pointer-events-none absolute bottom-0 left-0 h-px bg-primary"
                    style={{
                      animation: `olma-fs-fill ${INTERVAL}ms linear forwards`,
                      animationPlayState: held ? "paused" : "running",
                    }}
                  />
                ) : null}
              </li>
            );
          })}
        </ul>
      </div>
    </section>
  );
}

function PlayGlyph({ className }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" className={className}>
      <path d="M8 5v14l11-7z" />
    </svg>
  );
}
