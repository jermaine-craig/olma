"use client";

import { useEffect, useState } from "react";

const MODES = ["Default", "Email"];

const SAMPLES = [
  "can we move our meeting to thursday at 3",
  "Hi Sarah,\n\nCould we move our meeting to Thursday at 3pm?\n\nThanks",
];

export function ModeToggle() {
  const [active, setActive] = useState(0);

  useEffect(() => {
    const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (reduceMotion) return;

    const interval = setInterval(() => {
      setActive((prev) => (prev + 1) % MODES.length);
    }, 3200);
    return () => clearInterval(interval);
  }, []);

  return (
    <div className="relative h-full w-full">
      <div
        className="absolute left-1/2 top-8 sm:top-10 md:top-14 -translate-x-1/2 inline-grid grid-cols-2 items-center rounded-full border border-[var(--color-pill-border)] bg-[var(--color-pill-bg)] shadow-[var(--shadow-pill)] backdrop-blur-xl backdrop-saturate-150 p-1"
        aria-hidden="true"
      >
        <span
          className={
            "absolute top-1 bottom-1 left-1 w-[calc(50%-4px)] rounded-full bg-[var(--color-pill-control-strong)] transition-transform duration-500 ease-out " +
            (active === 1 ? "translate-x-full" : "translate-x-0")
          }
        />
        {MODES.map((mode, i) => (
          <span
            key={mode}
            className={
              "relative z-10 px-4 py-2 text-center text-[13px] font-medium leading-none transition-colors duration-300 " +
              (active === i
                ? "text-[var(--color-pill-fg)]"
                : "text-[var(--color-pill-fg-muted)]")
            }
          >
            {mode}
          </span>
        ))}
      </div>

      <div
        className="absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2 w-[calc(100%-2rem)] sm:w-[calc(100%-3rem)] max-w-[300px] rounded-[16px] bg-white px-4 py-3 text-left text-[13px] sm:text-[14px] leading-[1.45] text-[#26231f] whitespace-pre-line shadow-[0_1px_2px_rgba(10,13,18,0.06),0_4px_12px_rgba(10,13,18,0.08)]"
        aria-hidden="true"
      >
        <span
          className={
            "block transition-opacity duration-500 ease-out " +
            (active === 1 ? "opacity-100" : "opacity-0")
          }
        >
          {SAMPLES[1]}
        </span>
        <span
          className={
            "absolute inset-0 px-4 py-3 transition-opacity duration-500 ease-out " +
            (active === 0 ? "opacity-100" : "opacity-0")
          }
        >
          {SAMPLES[0]}
        </span>
      </div>
    </div>
  );
}
