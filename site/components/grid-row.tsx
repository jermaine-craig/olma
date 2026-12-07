import { cn } from "@/lib/utils";

// Narrow rails for content pages (legal, changelog, feedback). The landing uses
// the full --container-max; these read better in a tighter frame.
export const NARROW_CONTAINER = "max-w-[800px]";

// One row of the blueprint grid: a full-width band whose horizontal hairlines
// (top/bottom) bleed past the container, wrapping an inner container with
// border-x (the vertical rails). px insets the rails so they stay visible with
// margin on smaller screens (e.g. 1440 → ~1280 rails).
export function GridRow({
  topLine = false,
  bottomLine = false,
  className,
  children,
}: {
  topLine?: boolean;
  bottomLine?: boolean;
  className?: string;
  children: React.ReactNode;
}) {
  return (
    <div
      className={cn(
        "w-full px-6 md:px-12 xl:px-20",
        topLine && "border-t border-border",
        bottomLine && "border-b border-border"
      )}
    >
      <div
        className={cn(
          "mx-auto w-full max-w-[var(--container-max)] border-x border-border",
          className
        )}
      >
        {children}
      </div>
    </div>
  );
}
