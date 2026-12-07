import { VolumeMeter } from "./volume-meter";
import { Logo } from "./logo";

type RecorderPillMiniProps = {
  className?: string;
};

export function RecorderPillMini({ className }: RecorderPillMiniProps) {
  return (
    <div
      className={
        "relative inline-flex h-[52px] items-center gap-2.5 rounded-[var(--radius-pill)] border border-[var(--color-pill-border)] bg-[var(--color-pill-bg)] shadow-[var(--shadow-pill)] backdrop-blur-xl backdrop-saturate-150 pl-[12px] pr-[16px] " +
        (className ?? "")
      }
    >
      <VolumeMeter />

      <Logo
        aria-hidden="true"
        className="relative shrink-0 h-[26px] w-[26px] text-[var(--color-pill-fg)]"
      />
      <span className="relative text-[14px] leading-none font-medium text-[var(--color-pill-fg-muted)]">
        Listening
      </span>
    </div>
  );
}
