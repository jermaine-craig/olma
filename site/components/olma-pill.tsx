import { cn } from "@/lib/utils";
import { VolumeLogo } from "@/components/volume-logo";

// Pixel-exact web translation of Olma/OlmaRecorderPill.swift (the floating
// macOS recorder pill). Values are 1:1 with the SwiftUI source (1pt = 1px):
//   height 52 · corner-radius 18 · pad leading 18 / trailing 16
//   font: system 14 / regular (SF Pro on macOS) · row gaps 12 / 10 / 8 · spacer 24
//   fill olmaWarmCream rgb(250,250,249)/0.72 over blur · ink rgb(41,37,36)
//   primary text @0.65 · secondary @0.70 · dividers @0.12 · caret @0.25
//   keycap chip black/0.05 r4 pad 4/2 · triple shadow #0A0D12
const SYSTEM_FONT =
  '-apple-system, BlinkMacSystemFont, "SF Pro Text", "SF Pro", "Helvetica Neue", system-ui, sans-serif';

// Theme-aware: matches the dashboard surface (bg-card + border-border) and uses
// the foreground token, so on dark the pill reads like the app-demo card.
const INK = "hsl(var(--foreground))";
const ink = (a: number) => `hsl(var(--foreground) / ${a})`;

export type OlmaPillState = "idle" | "recording" | "processing" | "done";

type Spec = {
  mode?: string;
  primary?: string;
  secondary?: string;
  actions: { title: string; key?: string }[];
  meter?: boolean;
};

function spec(state: OlmaPillState, mode: string): Spec {
  switch (state) {
    case "idle":
      return { mode, secondary: "Press to dictate", actions: [{ title: "or", key: "⌥Space" }] };
    case "recording":
      return {
        mode,
        primary: "Listening",
        actions: [
          { title: "Done", key: "⏎" },
          { title: "Cancel", key: "esc" },
        ],
        meter: true,
      };
    case "processing":
      return { primary: "Transcribing", secondary: "one moment", actions: [] };
    case "done":
      return { primary: "Done", secondary: "pasted into place", actions: [{ title: "Close", key: "esc" }] };
  }
}

export function OlmaPill({
  state = "recording",
  mode = "Default",
  castShadow = false,
  mini = false,
  className,
  meterLevel,
}: {
  state?: OlmaPillState;
  mode?: string;
  castShadow?: boolean;
  mini?: boolean;
  className?: string;
  // Drive the volume meter deterministically (0–1) instead of its random
  // animation — used by the demo so the MP4 render is flicker-free.
  meterLevel?: number;
}) {
  const s = spec(state, mode);

  // Compact pill (used on mobile): just the volume meter + status label.
  if (mini) {
    return (
      <div
        className={cn(
          "relative inline-flex h-[52px] items-center gap-2.5 rounded-[18px] border border-border bg-card pl-[14px] pr-[16px] text-foreground",
          className
        )}
        style={{ fontFamily: SYSTEM_FONT, fontSize: 14, fontWeight: 400 }}
      >
        <VolumeLogo size={26} color="hsl(var(--foreground))" level={meterLevel} />
        <span style={{ color: ink(0.7) }}>{s.primary ?? "Listening"}</span>
      </div>
    );
  }

  return (
    <div
      className={cn(
        "relative inline-flex h-[52px] items-center rounded-[18px] border border-border bg-card pl-[18px] pr-[16px] leading-none text-foreground",
        className
      )}
      style={{
        fontFamily: SYSTEM_FONT,
        fontSize: 14,
        fontWeight: 400,
        boxShadow: castShadow
          ? "0 2px 3px rgba(10,13,18,0.18), 0 4px 8px rgba(10,13,18,0.14), 0 8px 16px rgba(10,13,18,0.20)"
          : undefined,
      }}
    >
      {/* content row — HStack(spacing: 0) */}
      <div className="flex items-center">
        <div className="flex items-center gap-3">
          {s.mode ? (
            <>
              <ModeChip title={s.mode} />
              <Divider />
            </>
          ) : null}

          <div className="flex items-center gap-[10px]">
            {s.primary ? <span style={{ color: ink(0.65) }}>{s.primary}</span> : null}
            {s.secondary ? <span style={{ color: ink(0.7) }}>{s.secondary}</span> : null}
          </div>
        </div>

        {/* recording: in-logo volume meter, inline with clear space each side */}
        {s.meter ? <VolumeLogo size={27} color={INK} className="mx-14" level={meterLevel} /> : null}

        {s.actions.length > 0 ? (
          <div className={cn("flex items-center gap-3", s.meter ? "" : "ml-6")}>
            {s.actions.map((a, i) => (
              <span key={a.title} className="flex items-center">
                {i > 0 ? <Divider className="mr-3" /> : null}
                <ActionLabel title={a.title} actionKey={a.key} />
              </span>
            ))}
          </div>
        ) : null}
      </div>
    </div>
  );
}

function ModeChip({ title }: { title: string }) {
  return (
    <div className="flex items-center">
      <span className="pr-2" style={{ color: INK }}>
        {title}
      </span>
      <Caret className="mt-[2px]" style={{ color: ink(0.25) }} />
    </div>
  );
}

function ActionLabel({ title, actionKey }: { title: string; actionKey?: string }) {
  return (
    <span className="flex items-center gap-2" style={{ color: ink(0.65) }}>
      <span>{title}</span>
      {actionKey ? (
        <span
          className="rounded-[4px] px-1 py-[2px]"
          style={{ backgroundColor: ink(0.06) }}
        >
          {actionKey}
        </span>
      ) : null}
    </span>
  );
}

function Divider({ className }: { className?: string }) {
  return (
    <span
      aria-hidden="true"
      className={cn("w-px", className)}
      style={{ height: 16, backgroundColor: ink(0.12) }}
    />
  );
}

function Caret({ className, style }: { className?: string; style?: React.CSSProperties }) {
  return (
    <svg
      width="9"
      height="6"
      viewBox="0 0 9 6"
      fill="none"
      aria-hidden="true"
      className={className}
      style={style}
    >
      <path
        d="M1 1L4.5 4.5L8 1"
        stroke="currentColor"
        strokeWidth="1.3"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  );
}
