import { CtaButton } from "@/components/cta-button";
import { BlurReveal } from "@/components/blur-reveal";
import { Reveal } from "@/components/reveal";

// Hero call-to-action: a large Maitree display headline, an Inter subhead, and a
// pill CTA. Sits on the theme surface and uses foreground tokens, so it works in
// light and dark. Sizing mirrors the reference hero. With `animate`, the headline
// does the sand/blur reveal and the subhead + CTA rise in just after.
export function HeroCta({
  title = "Say it. Olma writes it.",
  subtitle = "Press one key, speak naturally, and clean text lands in whatever app you’re in — on-device and private.",
  ctaLabel = "See how it works",
  ctaHref,
  cta,
  note,
  animate = false,
}: {
  title?: string;
  subtitle?: string;
  ctaLabel?: string;
  ctaHref?: string;
  cta?: React.ReactNode;
  note?: React.ReactNode;
  animate?: boolean;
}) {
  const ctaBlock = (
    <div className="mt-10 flex flex-col items-center gap-3">
      {cta ??
        (ctaHref ? (
          <CtaButton size="lg" label={ctaLabel} href={ctaHref} />
        ) : (
          <CtaButton size="lg" label={ctaLabel} />
        ))}
      {note ? (
        <p className="mt-4 text-[13px] font-normal text-foreground/40">{note}</p>
      ) : null}
    </div>
  );

  return (
    <section className="w-full text-foreground">
      <div className="mx-auto w-full max-w-[var(--container-max)] px-6 pb-24 pt-12 text-center sm:pb-32 sm:pt-16">
        <h1 className="mx-auto max-w-[20ch] font-serif text-[clamp(2.5rem,6.5vw,5.25rem)] font-normal leading-[1.05] tracking-[-0.01em] text-balance">
          {animate ? <BlurReveal text={title} /> : title}
        </h1>

        {animate ? (
          <Reveal delay={320} y={14}>
            <p className="mx-auto mt-6 max-w-[60ch] text-[clamp(1.0625rem,1.5vw,1.375rem)] font-normal leading-[1.5] text-pretty">
              {subtitle}
            </p>
          </Reveal>
        ) : (
          <p className="mx-auto mt-6 max-w-[60ch] text-[clamp(1.0625rem,1.5vw,1.375rem)] font-normal leading-[1.5] text-pretty">
            {subtitle}
          </p>
        )}

        {animate ? (
          <Reveal delay={480} y={14}>
            {ctaBlock}
          </Reveal>
        ) : (
          ctaBlock
        )}
      </div>
    </section>
  );
}
