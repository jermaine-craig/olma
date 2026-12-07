import { TopNav } from "@/components/top-nav";
import { Footer } from "@/components/footer";
import { GridRow, NARROW_CONTAINER } from "@/components/grid-row";
import { BetaDrawerProvider } from "@/components/beta-drawer-provider";
import { BetaDrawer } from "@/components/beta-drawer";
import { BetaCta } from "@/components/beta-cta";

// Shared dark page shell — the landing's chrome at a narrow 720px container:
// logo header (with a back-to-home link), blueprint rails, footer, beta drawer.
// Pages drop their content in as <GridRow className={NARROW_CONTAINER}>.
export function PageShell({ children }: { children: React.ReactNode }) {
  return (
    <div className="dark bg-background text-foreground">
      <BetaDrawerProvider>
        <div className="flex min-h-dvh flex-col overflow-x-hidden">
          <GridRow className={NARROW_CONTAINER}>
            <TopNav navLabel="Back to home" navHref="/" cta={<BetaCta size="sm" />} />
          </GridRow>

          {children}

          <GridRow topLine bottomLine className={NARROW_CONTAINER}>
            <Footer />
          </GridRow>
        </div>

        <BetaDrawer />
      </BetaDrawerProvider>
    </div>
  );
}
