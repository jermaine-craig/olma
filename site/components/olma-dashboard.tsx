import { cn } from "@/lib/utils";
import { Logo } from "@/components/logo";

// Replica of the Olma macOS app's main-window dashboard (Home), modelled 1:1 on
// ContentView.swift. Sidebar + content (no window chrome); colours follow the
// site theme; layout/spacing/sizing are the app's exact point values:
//   sidebar 265 · pageX 32 · DashboardCard pad-top 28 / bottom 24, gap 6
//   metric Maitree 44 (tracking -0.33) + suffix Maitree 18 · label sys-14
//   heatmap 52×7, spacing 3, cell ≤16 · sparkline gap 4, h48 · accent fills
// Stat numbers use Maitree (the app's display face) via var(--font-maitree);
// the website's own display font stays Inter. Recording titles are placeholders.
const MAITREE = "var(--font-maitree), Georgia, serif";

type NavItem = { key: string; label: string; icon: React.ReactNode };

const NAV: NavItem[] = [
  { key: "home", label: "Home", icon: <TriangleIcon /> },
  { key: "modes", label: "Modes", icon: <Logo className="h-[15px] w-[15px]" /> },
  { key: "dictionary", label: "Dictionary", icon: <DocIcon /> },
  { key: "settings", label: "Settings", icon: <EditIcon /> },
];

const RECORDINGS = [
  "Notes from the morning standup",
  "Reply to the design feedback thread",
  "Draft intro for the launch post",
  "Voice memo about the roadmap",
  "Quick reminder to follow up later",
  "Outline for the demo script",
  "Brainstorm for the new onboarding flow",
  "Call summary with the design team",
  "Bug notes for the export feature",
];

// 52×7 sparse activity (level 0–4), mostly empty with a recent dark cell — as in
// the app for a new install. Deterministic so SSR/CSR match.
const HEATMAP: number[][] = buildHeatmap();
// Active power-user fortnight. Time-saved tracks words (app derives it as
// words/40), so the two sparklines share a shape.
const WORDS_SPARK = [0.45, 0.7, 0.3, 0.85, 0.55, 0.15, 0.6, 1, 0.8, 0.4, 0.72, 0.95, 0.62, 0.5];
const SAVED_SPARK = WORDS_SPARK;

export function OlmaDashboard({ className }: { className?: string }) {
  return (
    <div
      className={cn(
        "mx-auto w-full max-w-[820px] overflow-hidden rounded-[16px] border border-border bg-card text-foreground font-normal",
        className
      )}
      style={{ fontFamily: "var(--font-inter)" }}
    >
      <div className="flex">
        {/* ── Sidebar (265) — full height, flush to the top ───────────── */}
        <aside className="flex w-[265px] shrink-0 flex-col px-3 pb-[18px] pt-4">
          <nav className="flex flex-col gap-1">
            {NAV.map((item) => (
              <div
                key={item.key}
                className={cn(
                  "flex items-center gap-2 rounded-[8px] px-[10px] py-[5px] text-[13px]",
                  item.key === "home"
                    ? "bg-foreground/[0.06] text-foreground"
                    : "text-muted-foreground"
                )}
              >
                <span className="flex h-4 w-4 items-center justify-center opacity-90">
                  {item.icon}
                </span>
                {item.label}
              </div>
            ))}
          </nav>

          <div className="mx-[10px] my-5 h-px" />

          <div className="mb-2 flex items-center justify-between px-[10px]">
            <span className="text-[13px] text-foreground/40">Recordings</span>
            <span className="text-[12px] leading-none text-muted-foreground">···</span>
          </div>

          <div className="flex flex-col">
            {RECORDINGS.map((t) => (
              <div
                key={t}
                className="truncate px-[10px] py-[5px] text-[13px] text-muted-foreground"
              >
                {t}
              </div>
            ))}
          </div>

        </aside>

        {/* ── Content column — toolbar, hairline, then the dashboard ──── */}
        <div className="min-w-0 flex-1">
          <div className="flex h-[56px] items-center justify-between px-8 text-[14px]">
            <ToolbarSelector label="Mic" value="MacBook Pro" />
            <span className="flex items-center gap-2 text-muted-foreground">
              Speak <Kbd>⌥S</Kbd>
            </span>
            <ToolbarSelector label="Mode" value="Email" />
          </div>
          <div className="mx-8 h-px" />
          <div className="px-8 pb-10 pt-1">
            <DashCard label="Recording hours" metric="42.6" suffix="hours" vizPad={0}>
              <Heatmap />
            </DashCard>

            <FaintDivider />

            <div className="flex">
              <DashCard
                label="Words transcribed"
                metric="312k"
                suffix="words"
                className="flex-1 pr-6"
              >
                <Sparkline values={WORDS_SPARK} />
              </DashCard>
              <div className="w-px self-stretch bg-foreground/10" />
              <DashCard
                label="Time saved vs typing"
                metric="130h"
                className="flex-1 pl-6"
              >
                <Sparkline values={SAVED_SPARK} />
              </DashCard>
            </div>

            <div className="flex justify-center pt-3">
              <span className="text-[13px] text-muted-foreground">Share feedback</span>
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}

function DashCard({
  label,
  metric,
  suffix,
  vizPad = 12,
  className,
  children,
}: {
  label: string;
  metric: string;
  suffix?: string;
  vizPad?: number;
  className?: string;
  children: React.ReactNode;
}) {
  return (
    <div className={cn("flex flex-col gap-[18px] pt-[28px] pb-[24px]", className)}>
      <span className="text-[14px] text-muted-foreground">{label}</span>
      <div className="flex items-baseline gap-2 pb-2">
        <span
          className="leading-none text-foreground"
          style={{ fontFamily: MAITREE, fontSize: 44, letterSpacing: "-0.33px" }}
        >
          {metric}
        </span>
        {suffix ? (
          <span
            className="text-muted-foreground"
            style={{ fontFamily: MAITREE, fontSize: 18 }}
          >
            {suffix}
          </span>
        ) : null}
      </div>
      <div style={{ paddingBottom: vizPad }}>{children}</div>
    </div>
  );
}

function Heatmap() {
  const heat = (level: number) =>
    level === 4
      ? "hsl(var(--foreground)/0.92)"
      : level === 3
        ? "hsl(var(--foreground)/0.62)"
        : level === 2
          ? "hsl(var(--foreground)/0.40)"
          : level === 1
            ? "hsl(var(--foreground)/0.20)"
            : "hsl(var(--foreground)/0.06)";
  return (
    <div className="flex items-start gap-[3px]" style={{ height: 100 }}>
      {HEATMAP.map((col, i) => (
        <div key={i} className="flex flex-1 flex-col gap-[3px]">
          {col.map((level, j) => (
            <div
              key={j}
              className="aspect-square rounded-[1.5px]"
              style={{ backgroundColor: heat(level), maxWidth: 16 }}
            />
          ))}
        </div>
      ))}
    </div>
  );
}

function Sparkline({ values }: { values: number[] }) {
  const max = Math.max(...values, 1);
  return (
    <div className="flex items-end gap-[4px]" style={{ height: 48 }}>
      {values.map((v, i) => {
        const ratio = v / max;
        const h = v > 0 ? Math.max(3, ratio * 48) : 3;
        // Opacity tracks height, so taller bars read stronger — more dynamic.
        const opacity = v > 0 ? 0.32 + ratio * 0.56 : 0.07;
        return (
          <div
            key={i}
            className="flex-1 rounded-[1px]"
            style={{ height: h, backgroundColor: `hsl(var(--foreground)/${opacity})` }}
          />
        );
      })}
    </div>
  );
}

function FaintDivider() {
  return <div className="h-px bg-foreground/10" />;
}

function ToolbarSelector({ label, value }: { label: string; value: string }) {
  return (
    <span className="flex items-center gap-1.5">
      <span className="text-muted-foreground">{label}</span>
      <span className="text-foreground">{value}</span>
      <Caret />
    </span>
  );
}

function Kbd({ children }: { children: React.ReactNode }) {
  return (
    <span className="rounded-[4px] bg-foreground/[0.06] px-[6px] py-[2px] text-[13px] tabular-nums text-muted-foreground">
      {children}
    </span>
  );
}

function Caret() {
  return (
    <svg width="9" height="6" viewBox="0 0 9 6" fill="none" aria-hidden="true" className="text-muted-foreground">
      <path d="M1 1L4.5 4.5L8 1" stroke="currentColor" strokeWidth="1.3" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

/* ── Icons — exact app SVGs (Olma/Assets.xcassets/OlmaIcon*), tinted to text ── */
function TriangleIcon() {
  return (
    <svg width="15" height="15" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
      <path d="M12 3L22.3923 21H1.6077L12 3Z" />
    </svg>
  );
}
function DocIcon() {
  return (
    <svg width="15" height="15" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
      <path d="M15 2L20 7V22H4V2H15Z" />
    </svg>
  );
}
function EditIcon() {
  return (
    <svg width="15" height="15" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
      <path d="M18.5 4H15.5L4.5 15L3.5 20L4.5 21L9 20L20 8.5L20.5 7L18.5 4Z" />
    </svg>
  );
}
function buildHeatmap(): number[][] {
  // 52 columns × 7 rows. Deterministic (no Math.random → SSR/CSR match) and
  // dense, like a daily power-user: most days active, ramping up recently, with
  // lighter weekends.
  const cols: number[][] = [];
  for (let w = 0; w < 52; w++) {
    const col: number[] = [];
    for (let d = 0; d < 7; d++) {
      const noise = (w * 73 + d * 19 + w * d * 3) % 100;
      const recency = w > 40 ? 22 : w > 30 ? 14 : w > 18 ? 6 : 0;
      const weekend = d === 0 || d === 6 ? -16 : 0;
      const score = noise + recency + weekend;
      const lvl = score > 86 ? 4 : score > 68 ? 3 : score > 48 ? 2 : score > 26 ? 1 : 0;
      col.push(lvl);
    }
    cols.push(col);
  }
  return cols;
}
