import type { Metadata } from "next";
import { PageShell } from "@/components/page-shell";
import { GridRow, NARROW_CONTAINER } from "@/components/grid-row";
import { DownloadButton } from "@/components/download-button";
import { DOWNLOAD_URL, VERSION } from "@/lib/release";

export const metadata: Metadata = {
  title: "Olma Beta",
  description: "Download the Olma beta for Mac.",
  // Unlisted: keep this page out of search indexes and the sitemap. It's only
  // reachable by people we hand the link to.
  robots: { index: false, follow: false },
};

export default function BetaPage() {
  return (
    <PageShell>
      <GridRow topLine className={NARROW_CONTAINER}>
        <section className="px-6 py-16 text-center sm:py-20 md:px-12">
          <h1 className="font-serif text-[clamp(2.25rem,5vw,3.25rem)] font-normal leading-[1.1] tracking-[-0.01em] text-foreground">
            Olma beta
          </h1>
          <p className="text--paragraph-muted mx-auto mt-5 max-w-[46ch]">
            Fast, private dictation for Mac, fully on-device. This is an early
            build for testers, so expect the odd rough edge.
          </p>

          <div className="mt-10 flex flex-col items-center gap-3">
            <DownloadButton size="sm" href={DOWNLOAD_URL} version={VERSION} />
            <p className="mt-4 text-[13px] font-normal text-foreground/40">
              Version {VERSION} · Apple Silicon · macOS 14 or later
            </p>
          </div>

          <div className="mx-auto mt-16 max-w-md text-left">
            <h2 className="text-[15px] font-medium text-foreground">Setup</h2>
            <ol className="mt-3 list-decimal space-y-2 pl-5 text-[14px] leading-[1.6] text-muted-foreground">
              <li>Open the downloaded DMG and drag Olma into Applications.</li>
              <li>
                Open Olma. On first launch, grant Microphone and Accessibility
                access when prompted.
              </li>
              <li>Pick a shortcut, then hold it and start talking.</li>
            </ol>
            <p className="mt-6 text-[14px] text-muted-foreground">
              Hit a bug?{" "}
              <a
                className="underline transition-colors hover:text-foreground"
                href="/feedback"
              >
                Send feedback
              </a>
              .
            </p>
          </div>
        </section>
      </GridRow>
    </PageShell>
  );
}
