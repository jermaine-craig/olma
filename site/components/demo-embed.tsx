"use client";

import { DesktopScene } from "@/components/demo/desktop-scene";
import { cn } from "@/lib/utils";

// The live demo scene as an inline hero element — the exact studio output, just
// HTML/CSS (no heavy MP4, no compression flicker). Shows the opening frame as a
// poster; a click plays it through with sound and the controls live inside.
export function DemoEmbed({ className }: { className?: string }) {
  return (
    <div
      className={cn(
        // `isolate` keeps the scene's internal z-index (the play/pause overlay)
        // contained, so siblings like the modal close button can sit above it.
        "relative isolate aspect-[16/9] w-full overflow-hidden rounded-2xl bg-black ring-1 ring-white/10",
        "shadow-[0_30px_80px_-24px_rgba(0,0,0,0.65)]",
        className
      )}
    >
      <DesktopScene embed />
    </div>
  );
}
