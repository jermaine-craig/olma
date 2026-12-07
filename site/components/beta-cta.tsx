"use client";

import { track } from "@vercel/analytics";
import { CtaButton } from "@/components/cta-button";
import { notifyDownload } from "@/lib/notify-download";
import { DOWNLOAD_URL, VERSION } from "@/lib/release";

// The primary CTA — downloads the latest notarised DMG directly (no detour via
// /beta), and fires the "download" analytics event carrying the version so
// downloads can be broken down by release. The /beta page still hosts the setup
// steps for anyone who lands there directly.
export function BetaCta({
  size = "default",
  label = "Download beta",
  className,
}: {
  size?: "sm" | "default" | "lg";
  label?: string;
  className?: string;
}) {
  return (
    <CtaButton
      size={size}
      label={label}
      className={className}
      href={DOWNLOAD_URL}
      download
      onClick={() => {
        track("download", { version: VERSION });
        notifyDownload(VERSION);
      }}
    />
  );
}
