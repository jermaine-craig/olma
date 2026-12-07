import { cn } from "@/lib/utils";

// Divider-separated feature columns (same shape as StatsRow, but features rather
// than metrics — appropriate pre-launch). Theme-aware, Inter, shared paragraph token.
const FEATURES = [
  {
    icon: <LockIcon />,
    title: "On-device & private",
    desc: "Your voice and text never leave your Mac — no cloud, no account.",
  },
  {
    icon: <GlobeIcon />,
    title: "100+ languages",
    desc: "Dictate in the language you think in; Olma handles the rest.",
  },
  {
    icon: <WindowIcon />,
    title: "Works everywhere",
    desc: "Drop clean text into any app with a single keystroke.",
  },
  {
    icon: <SparkleIcon />,
    title: "Smart formatting",
    desc: "Turn rambling speech into tidy, ready-to-send text.",
  },
];

export function FeatureGrid({ className }: { className?: string }) {
  return (
    <section
      className={cn(
        "grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4",
        className
      )}
    >
      {FEATURES.map((f, i) => (
        <div
          key={f.title}
          className={cn(
            "flex flex-col px-6 py-10 lg:px-8 lg:py-12",
            i > 0 && "lg:border-l lg:border-border"
          )}
        >
          <span className="text-foreground">{f.icon}</span>
          <h3 className="mt-5 text-[1.0625rem] font-medium text-foreground">
            {f.title}
          </h3>
          <p className="text--paragraph-muted mt-2">{f.desc}</p>
        </div>
      ))}
    </section>
  );
}

const iconProps = {
  width: 22,
  height: 22,
  viewBox: "0 0 24 24",
  fill: "none",
  stroke: "currentColor",
  strokeWidth: 1.5,
  strokeLinecap: "round" as const,
  strokeLinejoin: "round" as const,
  "aria-hidden": true,
};

function LockIcon() {
  return (
    <svg {...iconProps}>
      <rect x="4" y="10.5" width="16" height="10" rx="2" />
      <path d="M8 10.5V7a4 4 0 0 1 8 0v3.5" />
    </svg>
  );
}
function GlobeIcon() {
  return (
    <svg {...iconProps}>
      <circle cx="12" cy="12" r="9" />
      <path d="M3 12h18M12 3c2.5 2.5 2.5 15 0 18M12 3c-2.5 2.5-2.5 15 0 18" />
    </svg>
  );
}
function WindowIcon() {
  return (
    <svg {...iconProps}>
      <rect x="3" y="4" width="18" height="16" rx="2" />
      <path d="M3 9h18" />
    </svg>
  );
}
function SparkleIcon() {
  return (
    <svg {...iconProps}>
      <path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8L12 3Z" />
    </svg>
  );
}
