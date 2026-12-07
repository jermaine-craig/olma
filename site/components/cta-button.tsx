import * as React from "react";
import { cn } from "@/lib/utils";

// Primary call-to-action. Reads the theme-aware --color-cta tokens, so it flips
// ink-on-ivory (light) / white-on-ink (dark) like the rest of the CTA surface.
// Renders an <a> when `href` is given, otherwise a <button>.
const SIZES = {
  sm: "h-11 px-5",
  default: "h-12 px-7",
  lg: "h-13 px-9",
} as const;

const BASE =
  "inline-flex items-center justify-center whitespace-nowrap rounded-full text-[0.875rem] font-normal " +
  "bg-[var(--color-cta)] text-[var(--color-cta-fg)] " +
  "transition-[opacity,transform] duration-150 hover:not-disabled:opacity-90 active:not-disabled:scale-[0.99] " +
  "focus-visible:outline-none focus-visible:ring-[length:var(--ring-width)] focus-visible:ring-ring " +
  "disabled:cursor-not-allowed disabled:opacity-50";

type Size = keyof typeof SIZES;
type CommonProps = { label?: string; size?: Size };

type AsAnchor = CommonProps &
  React.AnchorHTMLAttributes<HTMLAnchorElement> & { href: string };
type AsButton = CommonProps &
  React.ButtonHTMLAttributes<HTMLButtonElement> & { href?: undefined };

export type CtaButtonProps = AsAnchor | AsButton;

export function CtaButton(props: CtaButtonProps) {
  const { label = "Download", size = "default", className, ...rest } = props;
  const cls = cn(BASE, SIZES[size], className);

  if (rest.href !== undefined) {
    return (
      <a className={cls} {...rest}>
        {label}
      </a>
    );
  }
  return (
    <button type="button" className={cls} {...rest}>
      {label}
    </button>
  );
}
