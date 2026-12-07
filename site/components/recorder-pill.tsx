import { VolumeMeter } from "./volume-meter";

type RecorderPillProps = {
  mode?: string;
  status?: string;
  finishKey?: string;
  cancelKey?: string;
  className?: string;
};

export function RecorderPill({
  mode = "Default",
  status = "Listening",
  finishKey = "⌥S",
  cancelKey = "esc",
  className,
}: RecorderPillProps) {
  return (
    <div
      className={
        "relative inline-flex h-[52px] items-center rounded-[var(--radius-pill)] border border-[var(--color-pill-border)] bg-[var(--color-pill-bg)] shadow-[var(--shadow-pill)] backdrop-blur-xl backdrop-saturate-150 px-[18px] " +
        (className ?? "")
      }
    >
      <VolumeMeter />

      <div className="relative flex items-center gap-3 text-[14px] leading-none">
        <div className="flex items-center text-[var(--color-pill-fg)]">
          <span className="pr-2">{mode}</span>
          <Caret className="mt-[2px] opacity-25" />
        </div>

        <Divider />

        <span className="text-[var(--color-pill-fg-muted)]">{status}</span>
      </div>

      <div className="relative ml-6 flex items-center gap-3 text-[14px] leading-none">
        <ActionLabel title="Done" hotkey={finishKey} />
        <Divider />
        <ActionLabel title="Cancel" hotkey={cancelKey} />
      </div>
    </div>
  );
}

function ActionLabel({ title, hotkey }: { title: string; hotkey: string }) {
  return (
    <span className="flex items-center gap-2 text-[var(--color-pill-fg-muted)]">
      <span>{title}</span>
      <span className="rounded bg-[var(--color-pill-control)] px-[6px] py-[2px] tabular-nums">
        {hotkey}
      </span>
    </span>
  );
}

function Divider() {
  return (
    <span aria-hidden="true" className="h-4 w-px bg-[var(--color-pill-divider)]" />
  );
}

function Caret({ className }: { className?: string }) {
  return (
    <svg
      width="8"
      height="5"
      viewBox="0 0 8 5"
      fill="none"
      aria-hidden="true"
      className={className}
    >
      <path
        d="M1 1L4 4L7 1"
        stroke="var(--color-pill-fg)"
        strokeWidth="1.25"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  );
}
