import Image from "next/image";
import { cn } from "@/lib/utils";
import { OlmaPillDemo } from "@/components/olma-pill-demo";

// Illustration — Olma works in every app. A document window with a row of app
// icons in its title bar (any of these), dictated text with a blinking caret,
// and the recorder pill popping in above it. Used by the "works in every app"
// row.
// Slack and Notes ship as full app tiles; Gmail is a bare mark, so it gets a tile.
const APPS = [
  { src: "/demo-icons/gmail.png", label: "Gmail", tile: true },
  { src: "/demo-icons/slack.png", label: "Slack", tile: false },
  { src: "/demo-icons/notes.png", label: "Notes", tile: false },
];

export function EveryApp({ className }: { className?: string }) {
  return (
    <div
      className={cn(
        "relative flex h-full w-full items-center justify-center px-6 py-4 lg:py-8",
        className
      )}
    >
      <div className="relative w-full max-w-[300px] lg:translate-y-3">
        {/* Recorder pill — pops in above the document */}
        <div className="absolute left-1/2 top-0 z-10 -translate-x-1/2 -translate-y-[80%]">
          <OlmaPillDemo state="recording" mini />
        </div>

        {/* Document window */}
        <div className="overflow-hidden rounded-xl border border-border bg-card">
          {/* Title bar — app icons, i.e. any of these */}
          <div className="flex items-center gap-2 border-b border-border px-3 py-2">
            {APPS.map((a) => (
              <span
                key={a.label}
                className={cn(
                  "flex h-6 w-6 items-center justify-center overflow-hidden rounded-[7px]",
                  a.tile && "bg-white"
                )}
              >
                <Image
                  src={a.src}
                  alt={a.label}
                  width={28}
                  height={28}
                  className={
                    a.tile ? "h-4 w-4 object-contain" : "h-full w-full object-cover"
                  }
                />
              </span>
            ))}
          </div>

          {/* Dictated text + caret */}
          <div className="space-y-2 p-4">
            <span className="block h-2.5 w-[88%] rounded-full bg-foreground/15" />
            <span className="block h-2.5 w-full rounded-full bg-foreground/15" />
            <span className="block h-2.5 w-[64%] rounded-full bg-foreground/15" />
            <span className="flex items-center gap-1.5">
              <span className="block h-2.5 w-[34%] rounded-full bg-foreground/15" />
              <span className="block h-4 w-[2px] animate-pulse bg-foreground/55" />
            </span>
          </div>
        </div>
      </div>
    </div>
  );
}
