import { cn } from "@/lib/utils";

// Illustration — teach Olma your words (like the app's vocabulary list). The
// wrong spelling sits in a pill with a strike-through that draws across it on a
// loop; an arrow points to a pill with the right spelling. Used by the "your
// words, spelled your way" row.
export function SpellingFix({ className }: { className?: string }) {
  return (
    <div
      className={cn(
        "relative flex h-full w-full items-center justify-center px-4",
        className
      )}
    >
      <style>{`
        @keyframes olma-strike { 0%,12% { transform: scaleX(0); } 42%,86% { transform: scaleX(1); } 100% { transform: scaleX(0); } }
        @keyframes olma-strike-dim { 0%,12% { opacity: 1; } 42%,86% { opacity: 0.4; } 100% { opacity: 1; } }
        @media (prefers-reduced-motion: reduce) {
          .olma-strike-line { transform: scaleX(1) !important; animation: none !important; }
          .olma-strike-word { opacity: 0.4 !important; animation: none !important; }
        }
      `}</style>

      <div className="flex items-center gap-3">
        {/* Wrong spelling — struck through */}
        <span className="relative inline-flex items-center rounded-full border border-border bg-secondary px-4 py-2 text-[clamp(0.95rem,1.7vw,1.25rem)] font-medium text-foreground">
          <span
            className="olma-strike-word"
            style={{ animation: "olma-strike-dim 2s ease-in-out infinite" }}
          >
            Ulma
          </span>
          <span
            aria-hidden="true"
            className="olma-strike-line absolute left-4 right-4 top-1/2 h-[2px] origin-left -translate-y-1/2 rounded-full bg-foreground/70"
            style={{ animation: "olma-strike 2s ease-in-out infinite" }}
          />
        </span>

        <Arrow className="h-5 w-5 shrink-0 text-muted-foreground" />

        {/* Correct spelling */}
        <span className="inline-flex items-center rounded-full border border-border bg-secondary px-4 py-2 text-[clamp(0.95rem,1.7vw,1.25rem)] font-medium text-foreground">
          Olma
        </span>
      </div>
    </div>
  );
}

function Arrow({ className }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.75"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      className={className}
    >
      <path d="M5 12h14M13 6l6 6-6 6" />
    </svg>
  );
}
