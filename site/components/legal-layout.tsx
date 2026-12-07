import { PageShell } from "./page-shell";
import { GridRow, NARROW_CONTAINER } from "./grid-row";

type LegalLayoutProps = {
  title: string;
  lastUpdated: string;
  children: React.ReactNode;
};

export function LegalLayout({ title, lastUpdated, children }: LegalLayoutProps) {
  return (
    <PageShell>
      <GridRow topLine className={NARROW_CONTAINER}>
        <article className="px-6 py-16 sm:py-20 md:px-12">
          <h1 className="mb-2 font-serif text-[clamp(2.25rem,5vw,3.25rem)] font-normal leading-[1.1] tracking-[-0.01em] text-foreground">
            {title}
          </h1>
          <p className="mb-10 text-[15px] text-muted-foreground">
            Last updated {lastUpdated}
          </p>
          <div className="legal-body space-y-5 text-[15px] font-normal leading-[1.65] text-foreground">
            {children}
          </div>
        </article>
      </GridRow>
    </PageShell>
  );
}
