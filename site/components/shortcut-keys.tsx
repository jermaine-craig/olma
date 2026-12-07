import { cn } from "@/lib/utils";

// Illustration — pick any shortcut: three keycaps press in a staggered wave on a
// loop. Used by the "trigger it however suits you" row.
const KEYS = [
  { label: "⌘", w: "w-14" },
  { label: "S", w: "w-14" },
];

export function ShortcutKeys({ className }: { className?: string }) {
  return (
    <div
      className={cn(
        "relative flex h-full w-full items-center justify-center",
        className
      )}
    >
      <style>{`
        @keyframes olma-key-press {
          0%, 12% { transform: translateY(0); }
          20%, 30% { transform: translateY(3px); }
          40%, 100% { transform: translateY(0); }
        }
        @keyframes olma-key-lit {
          0%, 12% { opacity: 0; }
          20%, 30% { opacity: 1; }
          40%, 100% { opacity: 0; }
        }
        @media (prefers-reduced-motion: reduce) {
          .olma-key { animation: none !important; }
          .olma-key-glow { display: none; }
        }
      `}</style>
      <div className="flex items-end gap-3">
        {KEYS.map((k, i) => (
          <div
            key={k.label}
            className={cn(
              "olma-key relative flex h-14 items-center justify-center rounded-xl border border-border bg-secondary text-[15px] font-medium text-foreground",
              k.w
            )}
            style={{ animation: `olma-key-press 3s ease-in-out ${i * 0.45}s infinite` }}
          >
            <span
              className="olma-key-glow pointer-events-none absolute inset-0 rounded-xl bg-foreground/10"
              style={{ animation: `olma-key-lit 3s ease-in-out ${i * 0.45}s infinite` }}
              aria-hidden="true"
            />
            <span className="relative">{k.label}</span>
          </div>
        ))}
      </div>
    </div>
  );
}
