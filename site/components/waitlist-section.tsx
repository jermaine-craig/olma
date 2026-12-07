"use client";

import { useEffect, useState } from "react";
import { WaitlistForm } from "./waitlist-form";
import { RecorderPillMini } from "./recorder-pill-mini";
import { FeaturesList } from "./features-list";

type Phase = "idle" | "opt" | "both";

const SEQUENCE: { phase: Phase; duration: number }[] = [
  { phase: "idle", duration: 1100 },
  { phase: "opt", duration: 320 },
  { phase: "both", duration: 3900 },
];

export function WaitlistSection() {
  const [submitted, setSubmitted] = useState<{ email: string } | null>(null);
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

  if (submitted) {
    return (
      <div key="success" role="status" aria-live="polite">
        <div className="animate-enter [animation-delay:0ms] mb-7 flex h-[52px] items-center justify-center">
          <div
            aria-hidden="true"
            className={
              "transition-all duration-[380ms] ease-out " +
              (pillVisible
                ? "opacity-100 translate-y-0 scale-100"
                : "opacity-0 translate-y-3 scale-90")
            }
          >
            <RecorderPillMini />
          </div>
        </div>
        <div
          aria-hidden="true"
          className="animate-enter [animation-delay:60ms] mb-7 flex items-center justify-center gap-2 text-[2rem]"
        >
          <Key pressed={optPressed}>⌥</Key>
          <Key pressed={sPressed}>S</Key>
        </div>
        <p className="animate-enter [animation-delay:150ms] text-[1.25rem] md:text-[1.375rem] font-medium leading-[1.625] text-pretty text-[var(--color-muted)] mb-9 mx-auto max-w-md">
          You&apos;re in. We&apos;ll email you when Olma is ready.
        </p>
        <button
          type="button"
          onClick={() => setSubmitted(null)}
          className="animate-enter [animation-delay:230ms] inline-flex h-12 items-center justify-center gap-2 rounded-full bg-[var(--color-cta)] px-7 text-[15px] font-medium leading-tight tracking-[-0.005em] text-[var(--color-cta-fg)] transition-[filter,transform] duration-150 hover:brightness-[1.15] active:scale-[0.995]"
        >
          Go back
        </button>
      </div>
    );
  }

  return (
    <div key="idle">
      {/* Pill — pops in above the command keys when ⌥S is "pressed" */}
      <div className="animate-enter [animation-delay:0ms] mb-7 flex h-[52px] items-center justify-center">
        <div
          aria-hidden="true"
          className={
            "transition-all duration-[380ms] ease-out " +
            (pillVisible
              ? "opacity-100 translate-y-0 scale-100"
              : "opacity-0 translate-y-3 scale-90")
          }
        >
          <RecorderPillMini />
        </div>
      </div>

      {/* Command keys, sitting above the headline */}
      <div
        aria-hidden="true"
        className="animate-enter [animation-delay:60ms] mb-7 flex items-center justify-center gap-2 text-[2rem]"
      >
        <Key pressed={optPressed}>⌥</Key>
        <Key pressed={sPressed}>S</Key>
      </div>

      <p className="animate-enter [animation-delay:150ms] text-[1.25rem] md:text-[1.375rem] font-medium leading-[1.625] text-pretty text-[var(--color-muted)] mb-9 mx-auto max-w-md">
        A fast, private dictation app for Mac.
      </p>
      <div className="max-w-lg mx-auto mb-6">
        <WaitlistForm onSuccess={(email) => setSubmitted({ email })} />
      </div>
      <p className="animate-enter [animation-delay:230ms] text-[13px] leading-snug text-[var(--color-muted)]">
        Free and{" "}
        <a
          href="https://github.com/jermaine-craig/olma"
          target="_blank"
          rel="noopener noreferrer"
          className="underline underline-offset-2 hover:text-[var(--color-foreground)]"
        >
          open source
        </a>
      </p>
      <FeaturesList className="hidden animate-enter [animation-delay:290ms] mb-24 sm:mb-32" />
    </div>
  );
}

function Key({
  children,
  pressed,
  className,
}: {
  children: React.ReactNode;
  pressed: boolean;
  className?: string;
}) {
  return (
    <span
      aria-hidden="true"
      className={
        "inline-flex h-[1.23em] w-[1.23em] items-center justify-center rounded-[0.27em] " +
        "border border-[var(--color-pill-border)] font-sans font-medium leading-none text-[var(--color-pill-fg)] " +
        "backdrop-blur-xl backdrop-saturate-150 " +
        "transition-[background-color,opacity] duration-150 ease-out " +
        (pressed
          ? "bg-[var(--color-pill-control-strong)] opacity-100 "
          : "bg-[var(--color-pill-control)] opacity-85 ") +
        (className ?? "")
      }
    >
      <span className="text-[0.54em]">{children}</span>
    </span>
  );
}
