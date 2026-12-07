"use client";

import { Fragment, useEffect, useRef, useState } from "react";
import { cn } from "@/lib/utils";

// Scroll-triggered "sand dissolve" text reveal. Each unit (char or word) starts
// blurred, transparent and nudged in the wind direction, then settles crisp in a
// staggered sweep when scrolled into view — like sand blown into place. Honours
// reduced-motion (shows immediately). `text` is exposed to assistive tech via
// aria-label; the animated pieces are aria-hidden.
type BlurRevealProps = {
  text: string;
  className?: string;
  by?: "char" | "word";
  stagger?: number; // ms between units
  duration?: number; // ms per unit
  blur?: number; // px, initial blur
  x?: number; // px, initial offset (wind direction)
  y?: number; // px, initial offset
  once?: boolean; // play once, or replay each time it re-enters view
};

export function BlurReveal({
  text,
  className,
  by = "char",
  stagger = 40,
  duration = 700,
  blur = 12,
  x = 16,
  y = 6,
  once = true,
}: BlurRevealProps) {
  const ref = useRef<HTMLSpanElement>(null);
  const [shown, setShown] = useState(false);

  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      setShown(true);
      return;
    }
    const io = new IntersectionObserver(
      ([entry]) => {
        if (entry.isIntersecting) {
          setShown(true);
          if (once) io.disconnect();
        } else if (!once) {
          setShown(false);
        }
      },
      { threshold: 0.25 }
    );
    io.observe(el);
    return () => io.disconnect();
  }, [once]);

  const words = text.split(" ");
  let unit = 0;

  return (
    <span ref={ref} className={cn("inline-block", className)} aria-label={text}>
      {words.map((word, wi) => (
        <Fragment key={wi}>
          <span className="inline-block">
            {(by === "char" ? Array.from(word) : [word]).map((piece, pi) => {
              const i = unit++;
              return (
                <span
                  key={pi}
                  aria-hidden="true"
                  className="inline-block will-change-[filter,transform,opacity]"
                  style={{
                    transition: `opacity ${duration}ms ease-out, filter ${duration}ms ease-out, transform ${duration}ms cubic-bezier(0.2,0.65,0.3,1)`,
                    transitionDelay: `${i * stagger}ms`,
                    opacity: shown ? 1 : 0,
                    filter: shown ? "blur(0px)" : `blur(${blur}px)`,
                    transform: shown ? "none" : `translate(${x}px, ${y}px)`,
                  }}
                >
                  {piece}
                </span>
              );
            })}
          </span>
          {/* breakable inter-word space (sibling, not trimmed) */}
          {wi < words.length - 1 ? " " : null}
        </Fragment>
      ))}
    </span>
  );
}
