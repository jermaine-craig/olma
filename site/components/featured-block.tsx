import { cn } from "@/lib/utils";
import { Button } from "@/components/ui/button";
import { Eyebrow, MediaFrame, ChevronRight } from "@/components/block-primitives";

// Block 1 — featured media + a linked list (layout after primora.xyz). Placeholder copy.
const ITEMS = [
  "How on-device AI is changing everyday writing",
  "Designing tools people actually keep coming back to",
  "Privacy by default: why local-first matters more now",
];

export function FeaturedBlock({ className }: { className?: string }) {
  return (
    <section
      className={cn(
        "grid grid-cols-1 gap-x-16 gap-y-12 lg:grid-cols-[1.4fr_1fr]",
        className
      )}
    >
      {/* Left — feature */}
      <div className="flex flex-col">
        <MediaFrame />
        <div className="mt-7 flex flex-wrap items-center justify-between gap-4">
          <h3 className="text-[clamp(1.5rem,3vw,2.25rem)] font-medium leading-tight tracking-[-0.02em] text-foreground text-balance">
            Find out more about Olma events
          </h3>
          <Button variant="secondary">Go to events</Button>
        </div>
      </div>

      {/* Right — list */}
      <div className="flex flex-col">
        <Eyebrow>Recent and featured</Eyebrow>
        <ul className="mt-6 flex flex-col">
          {ITEMS.map((item, i) => (
            <li
              key={item}
              className={cn(
                "flex items-center gap-5 py-5",
                i > 0 && "border-t border-border"
              )}
            >
              <span className="text-[clamp(1.05rem,1.4vw,1.25rem)] font-medium leading-snug text-foreground text-pretty">
                {item}
              </span>
              <ChevronRight className="ml-auto shrink-0 text-muted-foreground" />
            </li>
          ))}
        </ul>
        <div className="mt-6 flex justify-end">
          <Button>See all</Button>
        </div>
      </div>
    </section>
  );
}
