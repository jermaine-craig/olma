import type { Metadata } from "next";
import { PageShell } from "@/components/page-shell";
import { GridRow, NARROW_CONTAINER } from "@/components/grid-row";
import { FeedbackForm } from "@/components/feedback-form";
import { normaliseSource, cleanMeta } from "@/lib/feedback/types";

export const metadata: Metadata = {
  title: "Feedback · Olma",
  description: "Tell us what's working, what's broken, or what you wish Olma did.",
  robots: { index: false, follow: false },
};

export default async function FeedbackPage({
  searchParams,
}: {
  searchParams: Promise<{ source?: string; v?: string; os?: string; email?: string }>;
}) {
  const sp = await searchParams;
  const source = normaliseSource(sp.source);
  const appVersion = cleanMeta(sp.v);
  const os = cleanMeta(sp.os);
  const prefillEmail = cleanMeta(sp.email);

  return (
    <PageShell>
      <GridRow topLine className={NARROW_CONTAINER}>
        <FeedbackForm source={source} appVersion={appVersion} os={os} prefillEmail={prefillEmail} />
      </GridRow>
    </PageShell>
  );
}
