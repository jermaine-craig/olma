import { cn } from "@/lib/utils";

// Shared primitives for the editorial blocks (layouts modelled on primora.xyz).
// Theme-aware (design-system tokens), Inter throughout, placeholder media.

// Mono-style uppercase overline, optional leading accent square.
export function Eyebrow({
  children,
  square = false,
  className,
}: {
  children: React.ReactNode;
  square?: boolean;
  className?: string;
}) {
  return (
    <div className={cn("flex items-center gap-2.5", className)}>
      {square ? (
        <span aria-hidden="true" className="h-2.5 w-2.5 shrink-0 bg-primary" />
      ) : null}
      <span className="text-[12px] font-medium uppercase tracking-[0.16em] text-muted-foreground">
        {children}
      </span>
    </div>
  );
}

// Placeholder media frame — a neutral surface standing in for imagery/video.
// `grid` overlays faint guide lines (used by the split-feature block).
export function MediaFrame({
  aspect = "16 / 9",
  grid = false,
  className,
  children,
}: {
  aspect?: string;
  grid?: boolean;
  className?: string;
  children?: React.ReactNode;
}) {
  return (
    <div
      className={cn(
        "relative flex items-center justify-center overflow-hidden rounded-2xl border border-border bg-secondary",
        className
      )}
      style={{ aspectRatio: aspect }}
    >
      {grid ? (
        <div
          aria-hidden="true"
          className="absolute inset-0 opacity-[0.5]"
          style={{
            backgroundImage:
              "linear-gradient(to right, hsl(var(--foreground)/0.06) 1px, transparent 1px), linear-gradient(to bottom, hsl(var(--foreground)/0.06) 1px, transparent 1px)",
            backgroundSize: "12.5% 12.5%",
          }}
        />
      ) : null}
      {children ?? <ImageGlyph />}
    </div>
  );
}

function ImageGlyph() {
  return (
    <svg
      width="40"
      height="40"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.25"
      aria-hidden="true"
      className="text-muted-foreground/40"
    >
      <rect x="3" y="3" width="18" height="18" rx="2" />
      <circle cx="8.5" cy="8.5" r="1.5" />
      <path d="M21 15l-5-5L5 21" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

export function ChevronRight({ className }: { className?: string }) {
  return (
    <svg
      width="18"
      height="18"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.5"
      aria-hidden="true"
      className={className}
    >
      <path d="M9 6l6 6-6 6" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

// Small pixel-grid glyph used inside the CTA pill.
export function PixelGlyph({ className }: { className?: string }) {
  return (
    <span
      aria-hidden="true"
      className={cn("inline-block h-4 w-4 shrink-0 rounded-[2px] bg-primary", className)}
      style={{
        backgroundImage:
          "radial-gradient(currentColor 0.5px, transparent 0.6px)",
        backgroundSize: "3px 3px",
        color: "rgba(0,0,0,0.45)",
      }}
    />
  );
}
