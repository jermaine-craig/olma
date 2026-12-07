"use client";

import { useState } from "react";
import { BlurReveal } from "@/components/blur-reveal";
import { Button } from "@/components/ui/button";

// Workshop-only demo for the BlurReveal scroll animation. The Replay button
// remounts the reveal (via key) so it can be re-watched on demand.
export function BlurRevealDemo() {
  const [k, setK] = useState(0);
  return (
    <div
      data-demo="blur-reveal"
      className="flex w-full flex-col items-center gap-10 py-12"
    >
      <div key={k} className="text-center">
        <BlurReveal
          text="Say it. Olma writes it."
          className="font-serif text-[clamp(2rem,5vw,4rem)] font-normal leading-[1.1] tracking-[-0.01em] text-foreground"
        />
      </div>
      <Button variant="secondary" size="sm" onClick={() => setK((n) => n + 1)}>
        Replay
      </Button>
    </div>
  );
}
