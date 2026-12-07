"use client";

import { useEffect, useState } from "react";
import { OlmaPill, type OlmaPillState } from "@/components/olma-pill";

// Loops the pill in and out with the old hero pop animation (opacity + lift +
// scale). Holds visible, then briefly hides, then returns.
export function OlmaPillDemo({
  state = "recording",
  mini = false,
}: {
  state?: OlmaPillState;
  mini?: boolean;
}) {
  const [visible, setVisible] = useState(true);

  useEffect(() => {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      setVisible(true);
      return;
    }
    let timeout: ReturnType<typeof setTimeout>;
    const tick = (vis: boolean) => {
      setVisible(vis);
      timeout = setTimeout(() => tick(!vis), vis ? 4200 : 1400);
    };
    tick(true);
    return () => clearTimeout(timeout);
  }, []);

  return (
    <div
      className={
        "transition-all duration-[380ms] ease-out " +
        (visible
          ? "opacity-100 translate-y-0 scale-100"
          : "opacity-0 translate-y-3 scale-90")
      }
    >
      <OlmaPill state={state} mini={mini} />
    </div>
  );
}
