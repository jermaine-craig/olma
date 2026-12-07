import { cn } from "@/lib/utils";

// Block 2 — divider-separated stat columns (layout after primora.xyz). Placeholder copy.
const STATS = [
  { value: "3M+", label: "Users enabled", desc: "Reached through a fast, private dictation workflow." },
  { value: "120h", label: "Time saved", desc: "Typing time reclaimed across an active user base." },
  { value: "98%", label: "Accuracy", desc: "On-device transcription tuned for everyday speech." },
  { value: "0ms", label: "Cloud latency", desc: "Everything runs locally — nothing leaves the device." },
];

export function StatsRow({ className }: { className?: string }) {
  return (
    <section
      className={cn(
        "grid grid-cols-2 border-y border-border lg:grid-cols-4",
        className
      )}
    >
      {STATS.map((s, i) => (
        <div
          key={s.label}
          className={cn(
            "flex flex-col px-6 py-10 lg:px-8 lg:py-14",
            i > 0 && "lg:border-l lg:border-border"
          )}
        >
          <span className="text-[clamp(2.25rem,4vw,3.25rem)] font-medium leading-none tracking-[-0.02em] text-foreground">
            {s.value}
          </span>
          <span className="mt-12 text-[1.0625rem] font-medium text-foreground">
            {s.label}
          </span>
          <span className="text--paragraph-muted mt-2">{s.desc}</span>
        </div>
      ))}
    </section>
  );
}
