import { TopNav } from "@/components/top-nav";
import { HeroCta } from "@/components/hero-cta";
import { OlmaPillDemo } from "@/components/olma-pill-demo";
import { AppDemo } from "@/components/app-demo";
// import { FeatureShowcase } from "@/components/feature-showcase"; // hidden for now — still live at /design
import { AlternatingRows } from "@/components/alternating-rows";
import { CtaSection } from "@/components/cta-section";
import { Footer } from "@/components/footer";
import { BetaDrawerProvider } from "@/components/beta-drawer-provider";
import { BetaDrawer } from "@/components/beta-drawer";
import { BetaCta } from "@/components/beta-cta";
import { WatchDemoButton } from "@/components/watch-demo-button";
import { GridRow } from "@/components/grid-row";
import { Reveal } from "@/components/reveal";

export default function Home() {
  return (
    <div className="dark bg-background text-foreground">
      <BetaDrawerProvider>
      <div className="flex min-h-dvh flex-col overflow-x-hidden">
        <GridRow>
          <Reveal y={8}>
            <TopNav cta={<BetaCta size="sm" />} />
          </Reveal>
        </GridRow>

        {/* Product — the recorder pill (mini on mobile) */}
        <GridRow>
          <Reveal y={18} delay={80}>
            <section className="flex justify-center px-6 pt-12 pb-2 md:pt-20 md:pb-10">
              <div className="md:hidden">
                <OlmaPillDemo state="recording" mini />
              </div>
              <div className="hidden md:block">
                <OlmaPillDemo state="recording" />
              </div>
            </section>
          </Reveal>
        </GridRow>

        {/* Hero */}
        <GridRow>
          <HeroCta
            animate
            cta={
              <div className="flex flex-wrap items-center justify-center gap-3">
                <BetaCta size="sm" />
                <WatchDemoButton size="sm" />
              </div>
            }
            note={
              <>
                Free and{" "}
                <a
                  href="https://github.com/jermaine-craig/olma"
                  target="_blank"
                  rel="noopener noreferrer"
                  className="underline underline-offset-2 hover:text-foreground"
                >
                  open source
                </a>{" "}
                · macOS 14 or later
              </>
            }
          />
        </GridRow>

        {/* App demo — scaled-down miniature so it never crushes on mobile.
            Slides up + fades in when scrolled into view. */}
        <GridRow>
          <Reveal y={40} duration={800}>
            <section className="flex justify-center overflow-hidden px-4 pt-4 sm:px-6">
              <AppDemo />
            </section>
          </Reveal>
        </GridRow>

        {/* Primary features — auto-advancing showcase. Hidden for now while the
            rows below are in progress; still viewable at /design. */}
        {/* <GridRow>
          <section className="py-20 md:py-24">
            <FeatureShowcase />
          </section>
        </GridRow> */}

        {/* Secondary features — framed box (32px gutter, hairline, rounded) around
            the heading (CTA styling) + alternating rows. py-8 lives on the GridRow
            rail container (not as box margin) so the blueprint rails run continuously
            through the gutter instead of collapsing; box gutter is mx-6 (24px, matching the
            page's mobile inset) on mobile, mx-8 on desktop.
            No inner padding. */}
        <GridRow className="py-8">
          <Reveal y={32}>
          <div className="mx-6 overflow-hidden rounded-2xl border border-border md:mx-8">
            <div className="px-6 py-12 text-center md:py-16">
              <h2 className="mx-auto max-w-[24ch] font-serif text-[clamp(1.5rem,3.375vw,2.625rem)] font-normal leading-[1.08] tracking-[-0.01em] text-foreground text-balance">
                Made to fit the way you work
              </h2>
            </div>
            <AlternatingRows />
          </div>
          </Reveal>
        </GridRow>

        {/* Closing CTA — first horizontal line lands here. Blur-reveals its
            heading (like the hero) and rises the body/CTA, so no outer Reveal. */}
        <GridRow topLine bottomLine>
          <CtaSection animate cta={<BetaCta size="sm" />} />
        </GridRow>

        {/* Footer — rails + a closing line at the very bottom */}
        <GridRow bottomLine>
          <Footer />
        </GridRow>
      </div>

      <BetaDrawer />
      </BetaDrawerProvider>
    </div>
  );
}
