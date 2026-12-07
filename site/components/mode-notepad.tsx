"use client";

import { useEffect, useState } from "react";
import { cn } from "@/lib/utils";

// Illustration — modes reshape the same words. A Default/Email toggle drives text
// that types itself out; switching mode retypes in the new shape. The whole thing
// sits in a card. Used by the "a mode for every moment" row.
const MODES = ["Default", "Email"];
const SAMPLES = [
  "can we move our meeting to thursday at 3",
  "Hi Sarah,\nCan we move to Thursday at 3pm?\nThanks",
];

const LINE = 26; // px — line-height for the typed text

export function ModeNotepad({ className }: { className?: string }) {
  const [mode, setMode] = useState(0);
  const [count, setCount] = useState(0);

  useEffect(() => {
    const text = SAMPLES[mode];
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      setCount(text.length);
      return;
    }
    setCount(0);
    let i = 0;
    let typer: ReturnType<typeof setTimeout>;
    let holder: ReturnType<typeof setTimeout>;
    const step = () => {
      i += 1;
      setCount(i);
      if (i < text.length) {
        typer = setTimeout(step, 45);
      } else {
        holder = setTimeout(
          () => setMode((m) => (m + 1) % MODES.length),
          2200
        );
      }
    };
    typer = setTimeout(step, 400);
    return () => {
      clearTimeout(typer);
      clearTimeout(holder);
    };
  }, [mode]);

  const typed = SAMPLES[mode].slice(0, count);

  return (
    <div
      className={cn(
        "relative flex h-full w-full items-center justify-center px-6 py-2",
        className
      )}
    >
      <style>{`
        @keyframes olma-caret { 0%,50% { opacity: 1 } 51%,100% { opacity: 0 } }
        .olma-caret { animation: olma-caret 1s steps(1) infinite; }
        @media (prefers-reduced-motion: reduce) { .olma-caret { animation: none; } }
      `}</style>

      {/* Card wrapping the whole illustration */}
      <div className="flex w-full max-w-[320px] flex-col items-center gap-4 rounded-xl border border-border bg-card px-5 py-4">
        {/* Mode toggle */}
        <div className="relative inline-grid grid-cols-2 items-center rounded-full border border-border bg-secondary p-1">
          <span
            className={cn(
              "absolute inset-y-1 left-1 w-[calc(50%-4px)] rounded-full bg-foreground/10 transition-transform duration-500 ease-out",
              mode === 1 && "translate-x-full"
            )}
            aria-hidden="true"
          />
          {MODES.map((m, i) => (
            <span
              key={m}
              className={cn(
                "relative z-10 px-4 py-1.5 text-center text-[12px] font-medium transition-colors",
                mode === i ? "text-foreground" : "text-muted-foreground"
              )}
            >
              {m}
            </span>
          ))}
        </div>

        {/* Text typed out, line by line */}
        <div className="w-full" style={{ minHeight: LINE * 3 }}>
          <p
            className="whitespace-pre-line text-left text-[14px] text-foreground"
            style={{ lineHeight: `${LINE}px` }}
            aria-hidden="true"
          >
            {typed}
            <span className="olma-caret ml-px inline-block h-[15px] w-[2px] translate-y-[2px] bg-foreground/70" />
          </p>
        </div>
      </div>
    </div>
  );
}
