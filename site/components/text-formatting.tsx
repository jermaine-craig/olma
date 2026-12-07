"use client";

import { useEffect, useState } from "react";

const RAW = "hey can we move our meeting tomorrow at 3 to thursday";
const CLEAN = "Hey — can we move our meeting tomorrow at 3pm to Thursday?";

type Phase = "raw" | "clean";

const SEQUENCE: { phase: Phase; duration: number }[] = [
  { phase: "raw", duration: 2200 },
  { phase: "clean", duration: 2600 },
];

export function TextFormatting() {
  const [phase, setPhase] = useState<Phase>("raw");

  useEffect(() => {
    const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (reduceMotion) {
      setPhase("clean");
      return;
    }

    let idx = 0;
    let timeout: ReturnType<typeof setTimeout>;
    const tick = () => {
      const step = SEQUENCE[idx];
      setPhase(step.phase);
      timeout = setTimeout(() => {
        idx = (idx + 1) % SEQUENCE.length;
        tick();
      }, step.duration);
    };
    tick();

    return () => clearTimeout(timeout);
  }, []);

  return (
    <div className="flex h-full w-full items-center justify-center p-6 sm:p-8">
      <div
        className="relative w-full max-w-[420px] rounded-[18px] border border-[var(--color-pill-border)] bg-[var(--color-pill-bg)] shadow-[var(--shadow-pill)] backdrop-blur-xl backdrop-saturate-150 px-5 py-4 text-[14px] sm:text-[16px] md:text-[18px] font-normal leading-snug text-[var(--color-pill-fg)]"
        aria-hidden="true"
      >
        <span
          className={
            "block transition-opacity duration-500 ease-out " +
            (phase === "raw" ? "opacity-100" : "opacity-0")
          }
        >
          {RAW}
        </span>
        <span
          className={
            "absolute inset-0 px-5 py-4 transition-opacity duration-500 ease-out " +
            (phase === "clean" ? "opacity-100" : "opacity-0")
          }
        >
          {CLEAN}
        </span>
      </div>
    </div>
  );
}
