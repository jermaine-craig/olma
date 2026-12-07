import type { Metadata } from "next";
import { PageShell } from "@/components/page-shell";
import { GridRow, NARROW_CONTAINER } from "@/components/grid-row";
import entries from "@/content/changelog.json";

export const metadata: Metadata = {
  title: "Changelog · Olma",
  description: "What's new in Olma, version by version.",
  robots: { index: true, follow: true },
};

type ChangelogEntry = {
  version: string;
  date: string;
  summary?: string;
  items: string[];
};

export default function ChangelogPage() {
  const log = entries as ChangelogEntry[];

  return (
    <PageShell>
      <GridRow topLine className={NARROW_CONTAINER}>
        {/* Heading — padded inside the rails */}
        <div className="px-6 pb-10 pt-16 sm:pt-20 md:px-12">
          <h1 className="mb-2 font-serif text-[clamp(2.25rem,5vw,3.25rem)] font-normal leading-[1.1] tracking-[-0.01em] text-foreground">
            Changelog
          </h1>
          <p className="text-[15px] text-muted-foreground">
            What&apos;s new in Olma, version by version.
          </p>
        </div>

        {/* Each entry is a full-width row; its top divider runs edge to edge.
            The first (latest) entry drops the divider so it reads as connected
            to the heading above. */}
        {log.map((entry, i) => (
          <section
            key={entry.version}
            className={`px-6 py-12 md:px-12 ${i === 0 ? "" : "border-t border-border"}`}
          >
            <div className="flex items-baseline gap-3">
              <h2 className="text-[19px] font-medium tracking-[-0.01em] text-foreground">
                {entry.version}
              </h2>
              <span className="text-[13px] text-muted-foreground">{entry.date}</span>
            </div>

            {entry.summary ? (
              <p className="mt-1.5 text-[15px] text-foreground">{entry.summary}</p>
            ) : null}

            <ul className="mt-3 space-y-2 text-[15px] leading-[1.6] text-muted-foreground">
              {entry.items.map((item, j) => (
                <li key={j} className="flex gap-2.5">
                  <span
                    aria-hidden
                    className="mt-[0.6em] h-1 w-1 shrink-0 rounded-full bg-muted-foreground"
                  />
                  <span>{item}</span>
                </li>
              ))}
            </ul>
          </section>
        ))}
      </GridRow>
    </PageShell>
  );
}
