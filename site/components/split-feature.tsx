import { cn } from "@/lib/utils";
import { CtaButton } from "@/components/cta-button";
import { MediaFrame } from "@/components/block-primitives";

// Block 4 — framed media beside a heading/body/CTA (layout after primora.xyz).
// Placeholder copy.
export function SplitFeature({ className }: { className?: string }) {
  return (
    <section
      className={cn(
        "grid grid-cols-1 items-center gap-12 lg:grid-cols-2 lg:gap-16",
        className
      )}
    >
      <MediaFrame aspect="1 / 1" grid />

      <div className="flex flex-col">
        <h2 className="text-[clamp(1.875rem,3.4vw,2.75rem)] font-medium leading-[1.1] tracking-[-0.02em] text-foreground text-balance">
          Speak once. Get clean text everywhere.
        </h2>
        <p className="text--paragraph-muted mt-6 max-w-[46ch]">
          Olma listens on-device, tidies up what you said, and drops the result
          straight into whatever app you happen to be working in.
        </p>
        <div className="mt-12">
          <CtaButton label="Talk to us" />
        </div>
      </div>
    </section>
  );
}
