import { cn } from "@/lib/utils";

// Illustration — time saved, with the same bar chart shape as the app dashboard
// sparkline (opacity tracks height). Bars rise in on load. Used by the "watch
// the time add up" row.
const BARS = [3, 5, 4, 7, 6, 9, 8, 11, 10, 13, 12, 15];

export function TimeSaved({ className }: { className?: string }) {
  const max = Math.max(...BARS);
  return (
    <div
      className={cn(
        "relative flex h-full w-full flex-col items-center justify-center gap-4 px-6",
        className
      )}
    >
      <style>{`
        @keyframes olma-bar-rise { from { transform: scaleY(0.12); opacity: 0.35; } to { transform: scaleY(1); opacity: 1; } }
        @media (prefers-reduced-motion: reduce) { .olma-bar { animation: none !important; transform: none !important; opacity: 1 !important; } }
      `}</style>

      <div className="text-center">
        <div className="font-serif text-[clamp(1.75rem,4vw,2.75rem)] leading-none text-foreground">
          14<span className="text-muted-foreground">h</span> 20
          <span className="text-muted-foreground">m</span>
        </div>
        <div className="mt-1.5 text-[11px] font-medium uppercase tracking-[0.16em] text-muted-foreground">
          saved so far
        </div>
      </div>

      <div className="flex h-12 w-full max-w-[220px] items-end gap-[5px]">
        {BARS.map((v, i) => {
          const ratio = v / max;
          const opacity = 0.32 + ratio * 0.56;
          return (
            <div
              key={i}
              className="olma-bar flex-1 origin-bottom rounded-[1px]"
              style={{
                height: `${Math.max(8, ratio * 100)}%`,
                backgroundColor: `hsl(var(--foreground)/${opacity})`,
                animation: `olma-bar-rise 0.6s ease-out ${i * 0.05}s both`,
              }}
            />
          );
        })}
      </div>
    </div>
  );
}
