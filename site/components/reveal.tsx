"use client";

import { useEffect, useRef, useState } from "react";
import { cn } from "@/lib/utils";

// Subtle scroll/entrance animation: fades + slides its children into place when
// they enter the viewport. Used to orchestrate the page (app window slides up,
// sections rise in, etc.). Honours reduced-motion (shows immediately).
type RevealProps = {
  children: React.ReactNode;
  className?: string;
  y?: number; // px slide distance (positive = rises up into place)
  x?: number; // px slide distance
  delay?: number; // ms
  duration?: number; // ms
  once?: boolean;
};

export function Reveal({
  children,
  className,
  y = 24,
  x = 0,
  delay = 0,
  duration = 700,
  once = true,
}: RevealProps) {
  const ref = useRef<HTMLDivElement>(null);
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
      { threshold: 0.1, rootMargin: "0px 0px -8% 0px" }
    );
    io.observe(el);
    return () => io.disconnect();
  }, [once]);

  return (
    <div
      ref={ref}
      className={cn(className)}
      style={{
        transition: `opacity ${duration}ms ease-out, transform ${duration}ms cubic-bezier(0.2,0.65,0.3,1)`,
        transitionDelay: `${delay}ms`,
        opacity: shown ? 1 : 0,
        transform: shown ? "none" : `translate(${x}px, ${y}px)`,
        willChange: "opacity, transform",
      }}
    >
      {children}
    </div>
  );
}
