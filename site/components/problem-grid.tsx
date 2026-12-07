import { cn } from "@/lib/utils";
import { Eyebrow, MediaFrame } from "@/components/block-primitives";

// Block 5 — eyebrow + three divider-separated illustrated columns (layout after
// primora.xyz). Placeholder copy.
const PROBLEMS = [
  {
    title: "Typing is the bottleneck",
    desc: "You think faster than you can type, and that gap quietly costs you all day.",
  },
  {
    title: "Tools break your flow",
    desc: "Copying between apps and cleaning up text keeps pulling you out of the work.",
  },
  {
    title: "Your words leave the device",
    desc: "Most dictation ships your audio to a server before you ever see a word.",
  },
];

export function ProblemGrid({ className }: { className?: string }) {
  return (
    <section className={className}>
      <div className="flex justify-center border-b border-border pb-5">
        <Eyebrow square>Industry problem</Eyebrow>
      </div>

      <div className="grid grid-cols-1 md:grid-cols-3">
        {PROBLEMS.map((p, i) => (
          <div
            key={p.title}
            className={cn(
              "flex flex-col items-center px-8 py-12 text-center",
              i > 0 && "md:border-l md:border-border"
            )}
          >
            <MediaFrame aspect="1 / 1" className="w-full max-w-[240px]" />
            <h3 className="mt-10 text-[clamp(1.25rem,2vw,1.625rem)] font-medium tracking-[-0.01em] text-foreground">
              {p.title}
            </h3>
            <p className="text--paragraph-muted mt-3 max-w-[34ch]">{p.desc}</p>
          </div>
        ))}
      </div>
    </section>
  );
}
