"use client";

import { useEffect, useRef } from "react";

export function VolumeMeter() {
  const barRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (reduceMotion) return;

    let rafId = 0;
    let target = 0.45;
    let value = 0.45;
    let nextTargetAt = 0;

    const tick = (time: number) => {
      if (time >= nextTargetAt) {
        const r = Math.random();
        if (r < 0.15) {
          target = 0.3 + Math.random() * 0.1;
        } else if (r < 0.9) {
          target = 0.4 + Math.random() * 0.15;
        } else {
          target = 0.55 + Math.random() * 0.1;
        }
        nextTargetAt = time + 220 + Math.random() * 280;
      }

      value += (target - value) * 0.09;
      const display = Math.max(0, value + (Math.random() - 0.5) * 0.014);

      if (barRef.current) {
        barRef.current.style.height = `${3 + display * 92}%`;
      }

      rafId = requestAnimationFrame(tick);
    };

    rafId = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(rafId);
  }, []);

  return (
    <div
      className="pointer-events-none absolute inset-0 overflow-hidden rounded-[var(--radius-pill)]"
      aria-hidden="true"
    >
      <div
        ref={barRef}
        className="absolute bottom-0 left-0 right-0 bg-[var(--color-pill-control)]"
        style={{ height: "3%" }}
      />
    </div>
  );
}
