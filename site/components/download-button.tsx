"use client";

import { track } from "@vercel/analytics";
import { CtaButton } from "@/components/cta-button";
import { notifyDownload } from "@/lib/notify-download";

// Wraps the primary download CTA so a click fires a Vercel Analytics custom
// event ("download"). Kept as a thin client component so the /beta page stays a
// server component (preserving its metadata + noindex robots tag). The event
// carries the version so downloads can be broken down by release in the
// Analytics dashboard.
export function DownloadButton({
  href,
  version,
  label = "Download for Mac",
  size = "sm",
}: {
  href: string;
  version: string;
  label?: string;
  size?: "sm" | "default" | "lg";
}) {
  return (
    <CtaButton
      size={size}
      label={label}
      href={href}
      download
      onClick={() => {
        track("download", { version });
        notifyDownload(version);
      }}
    />
  );
}
