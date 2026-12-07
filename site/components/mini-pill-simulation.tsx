"use client";

import { useEffect, useState } from "react";
import { RecorderPillMini } from "./recorder-pill-mini";

type Phase = "idle" | "opt" | "both";

const SEQUENCE: { phase: Phase; duration: number }[] = [
  { phase: "idle", duration: 1100 },
  { phase: "opt", duration: 320 },
  { phase: "both", duration: 3900 },
];

export function MiniPillSimulation() {
  const [phase, setPhase] = useState<Phase>("idle");

  useEffect(() => {
    const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (reduceMotion) {
      setPhase("both");
      return;
    }

    let index = 0;
    let timeout: ReturnType<typeof setTimeout>;

    const tick = () => {
      const step = SEQUENCE[index];
      setPhase(step.phase);
      timeout = setTimeout(() => {
        index = (index + 1) % SEQUENCE.length;
        tick();
      }, step.duration);
    };

    tick();
    return () => clearTimeout(timeout);
  }, []);

  const optPressed = phase === "opt" || phase === "both";
  const sPressed = phase === "both";
  const pillVisible = phase === "both";

  return (
    <div className="relative h-full w-full">
      <div
        className={
          "absolute left-1/2 top-8 sm:top-10 md:top-14 -translate-x-1/2 " +
          "transition-all duration-[380ms] ease-out " +
          (pillVisible
            ? "opacity-100 translate-y-0 scale-100"
            : "opacity-0 translate-y-3 scale-90")
        }
        aria-hidden="true"
      >
        <RecorderPillMini />
      </div>

      <div className="flex h-full w-full items-center justify-center gap-3" aria-hidden="true">
        <Key pressed={optPressed}>⌥</Key>
        <Key pressed={sPressed}>S</Key>
      </div>
    </div>
  );
}

function Key({
  children,
  pressed,
}: {
  children: React.ReactNode;
  pressed: boolean;
}) {
  return (
    <span
      className={
        "inline-flex h-16 w-16 items-center justify-center rounded-[14px] " +
        "border border-[var(--color-pill-border)] text-[28px] font-medium leading-none text-[var(--color-pill-fg)] " +
        "backdrop-blur-xl backdrop-saturate-150 " +
        "transition-[transform,background-color,opacity] duration-150 ease-out " +
        (pressed
          ? "bg-[var(--color-pill-control-strong)] opacity-100 scale-[0.94]"
          : "bg-[var(--color-pill-control)] opacity-85 scale-100")
      }
    >
      {children}
    </span>
  );
}
