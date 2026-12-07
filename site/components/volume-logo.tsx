"use client";

import { useEffect, useRef } from "react";
import { cn } from "@/lib/utils";

// Web recreation of the app's MinimalVolumeLogo: the faint Olma mark with a fill
// that rises from the bottom (clipped to the mark) driven by a simulated mic
// level. The mark SVG is used as a mask so the fill only shows through the dots.
const MASK: React.CSSProperties = {
  maskImage: "url(/olma-brand-ring.svg)",
  WebkitMaskImage: "url(/olma-brand-ring.svg)",
  maskSize: "contain",
  WebkitMaskSize: "contain",
  maskRepeat: "no-repeat",
  WebkitMaskRepeat: "no-repeat",
  maskPosition: "center",
  WebkitMaskPosition: "center",
};

export function VolumeLogo({
  size = 27,
  color = "rgb(41,37,36)",
  className,
  level,
}: {
  size?: number;
  color?: string;
  className?: string;
  // When provided (0–1), the fill height is controlled by the caller and the
  // internal random animation is skipped — so it can be driven deterministically
  // (e.g. by the demo timeline, for a flicker-free MP4 render).
  level?: number;
}) {
  const barRef = useRef<HTMLSpanElement>(null);
  const controlled = level !== undefined;

  useEffect(() => {
    if (controlled) return; // height is driven by the `level` prop
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      if (barRef.current) barRef.current.style.height = "50%";
      return;
    }
    let raf = 0;
    let target = 0.45;
    let value = 0.45;
    let nextAt = 0;
    const tick = (t: number) => {
      if (t >= nextAt) {
        const r = Math.random();
        target =
          r < 0.2
            ? 0.25 + Math.random() * 0.15
            : r < 0.85
              ? 0.45 + Math.random() * 0.25
              : 0.78 + Math.random() * 0.18;
        nextAt = t + 170 + Math.random() * 250;
      }
      value += (target - value) * 0.13;
      if (barRef.current) {
        barRef.current.style.height = `${Math.max(6, Math.round(value * 100))}%`;
      }
      raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [controlled]);

  const fillHeight = controlled
    ? `${Math.max(6, Math.min(100, Math.round((level as number) * 100)))}%`
    : "50%";

  return (
    <span
      aria-hidden="true"
      className={cn("relative inline-block shrink-0", className)}
      style={{ width: size, height: size }}
    >
      {/* faint base mark */}
      <span
        className="absolute inset-0"
        style={{ ...MASK, backgroundColor: color, opacity: 0.22 }}
      />
      {/* rising fill, clipped to the mark */}
      <span className="absolute inset-0 overflow-hidden" style={MASK}>
        <span
          ref={barRef}
          className="absolute inset-x-0 bottom-0"
          style={{ height: fillHeight, backgroundColor: color, opacity: 0.82 }}
        />
      </span>
    </span>
  );
}
