import { cn } from "@/lib/utils";

// Illustration — your voice stays on the device. A mic at the centre emits
// pulses that fade before they escape, with a small lock badge. Used by the
// showcase "private by default" feature.
export function OnDevice({ className }: { className?: string }) {
  return (
    <div
      className={cn(
        "relative flex h-full w-full items-center justify-center",
        className
      )}
    >
      <style>{`
        @keyframes olma-pulse { 0% { transform: scale(0.6); opacity: 0.5; } 100% { transform: scale(2.3); opacity: 0; } }
        @media (prefers-reduced-motion: reduce) { .olma-ring { animation: none !important; opacity: 0.16 !important; } }
      `}</style>

      <div className="relative flex h-24 w-24 items-center justify-center">
        {[0, 1, 2].map((i) => (
          <span
            key={i}
            className="olma-ring absolute inset-0 rounded-full border border-foreground/25"
            style={{ animation: `olma-pulse 3s ease-out ${i}s infinite` }}
            aria-hidden="true"
          />
        ))}

        <div className="relative flex h-16 w-16 items-center justify-center rounded-full border border-border bg-secondary">
          <MicGlyph className="h-7 w-7 text-foreground" />
          <span className="absolute -bottom-1 -right-1 flex h-7 w-7 items-center justify-center rounded-full border border-border bg-background">
            <LockGlyph className="h-3.5 w-3.5 text-foreground" />
          </span>
        </div>
      </div>
    </div>
  );
}

function MicGlyph({ className }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.6"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      className={className}
    >
      <rect x="9" y="2" width="6" height="12" rx="3" />
      <path d="M5 11a7 7 0 0 0 14 0M12 18v3" />
    </svg>
  );
}

function LockGlyph({ className }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      className={className}
    >
      <rect x="4" y="11" width="16" height="10" rx="2" />
      <path d="M8 11V7a4 4 0 0 1 8 0v4" />
    </svg>
  );
}
