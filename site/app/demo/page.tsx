import type { Metadata } from "next";
import { TopNav } from "@/components/top-nav";
import { HeroCta } from "@/components/hero-cta";
import { CtaSection } from "@/components/cta-section";
import { Footer } from "@/components/footer";
import { BetaDrawerProvider } from "@/components/beta-drawer-provider";
import { BetaDrawer } from "@/components/beta-drawer";
import { BetaCta } from "@/components/beta-cta";
import { GridRow } from "@/components/grid-row";
import { DemoEmbed } from "@/components/demo-embed";

export const metadata: Metadata = {
  title: "See Olma in action",
  description:
    "Watch Olma turn natural speech into clean text across Gmail, Slack, and Notes — hands-free, on-device, even translating French to English.",
};

// The public demo landing — same shape as the homepage, but leading with the film.
export default function DemoLanding() {
  return (
    <div className="dark bg-background text-foreground">
      <BetaDrawerProvider>
        <div className="flex min-h-dvh flex-col overflow-x-hidden">
          <GridRow>
            <TopNav cta={<BetaCta size="sm" />} />
          </GridRow>

          {/* Hero — headline + CTA */}
          <GridRow>
            <HeroCta
              title="Olma, in two minutes."
              subtitle="Watch one person reply to an email, post a Slack update, and write a note in French — hands-free. Olma cleans it up, formats it, and even translates."
              cta={<BetaCta size="sm" />}
              note="Available for macOS 14 or later"
            />
          </GridRow>

          {/* The film — the live studio scene, click to play with sound */}
          <GridRow>
            <section className="flex justify-center px-4 pb-16 sm:px-6">
              <DemoEmbed className="max-w-[1080px]" />
            </section>
          </GridRow>

          {/* Closing CTA */}
          <GridRow topLine bottomLine>
            <CtaSection cta={<BetaCta size="sm" />} />
          </GridRow>

          <GridRow bottomLine>
            <Footer />
          </GridRow>
        </div>

        <BetaDrawer />
      </BetaDrawerProvider>
    </div>
  );
}
