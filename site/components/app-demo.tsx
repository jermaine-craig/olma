"use client";

import { useEffect, useRef, useState } from "react";
import { OlmaDashboard } from "@/components/olma-dashboard";

// The dashboard is a fixed 820px-wide replica of the macOS app window. Reflowing
// it on small screens crushes the toolbar + sidebar, so instead we render it at
// full size and uniformly scale the whole thing down with a CSS transform — a
// true miniature, like a screenshot. transform: scale() doesn't affect layout,
// so we measure the available width and size the wrapper to the scaled box.
const DESIGN_WIDTH = 820;

export function AppDemo() {
  const frameRef = useRef<HTMLDivElement>(null);
  const contentRef = useRef<HTMLDivElement>(null);
  const [scale, setScale] = useState(1);
  const [height, setHeight] = useState<number>();

  useEffect(() => {
    const frame = frameRef.current;
    const content = contentRef.current;
    if (!frame || !content) return;

    const measure = () => {
      const next = Math.min(1, frame.clientWidth / DESIGN_WIDTH);
      setScale(next);
      setHeight(content.offsetHeight * next);
    };

    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(frame);
    observer.observe(content);
    return () => observer.disconnect();
  }, []);

  return (
    <div ref={frameRef} className="flex w-full justify-center">
      {/* Sizer collapses layout to the scaled box so flex can centre it. */}
      <div className="overflow-hidden" style={{ width: DESIGN_WIDTH * scale, height }}>
        <div
          ref={contentRef}
          className="origin-top-left"
          style={{
            width: DESIGN_WIDTH,
            transform: `scale(${scale})`,
            maskImage: "linear-gradient(to bottom, black 58%, transparent 100%)",
            WebkitMaskImage:
              "linear-gradient(to bottom, black 58%, transparent 100%)",
          }}
        >
          <OlmaDashboard />
        </div>
      </div>
    </div>
  );
}
