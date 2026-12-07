import { cn } from "@/lib/utils";
import { BlurReveal } from "@/components/blur-reveal";
import { Reveal } from "@/components/reveal";

// Closing call-to-action band (sits above the footer). Heading + line + a `cta`
// slot so callers pass their own button (e.g. the beta drawer trigger). With
// `animate`, the heading does the sand/blur reveal and the body + CTA rise in.
export function CtaSection({
  title = "Stop typing. Start talking.",
  subtitle = "Olma turns what you say into clean text, right where you’re working. Be first to try it.",
  cta,
  className,
  animate = false,
}: {
  title?: string;
  subtitle?: string;
  cta?: React.ReactNode;
  className?: string;
  animate?: boolean;
}) {
  return (
    <section className={cn(className)}>
      <div className="mx-auto w-full max-w-[var(--container-max)] px-6 py-24 text-center sm:py-28">
        <h2 className="mx-auto max-w-[18ch] font-serif text-[clamp(2rem,4.5vw,3.5rem)] font-normal leading-[1.08] tracking-[-0.01em] text-foreground text-balance">
          {animate ? <BlurReveal text={title} /> : title}
        </h2>

        {subtitle ? (
          animate ? (
            <Reveal delay={280} y={14}>
              <p className="text--paragraph-muted mx-auto mt-5 max-w-[48ch]">
                {subtitle}
              </p>
            </Reveal>
          ) : (
            <p className="text--paragraph-muted mx-auto mt-5 max-w-[48ch]">
              {subtitle}
            </p>
          )
        ) : null}

        {cta ? (
          animate ? (
            <Reveal delay={440} y={14}>
              <div className="mt-10 flex justify-center">{cta}</div>
            </Reveal>
          ) : (
            <div className="mt-10 flex justify-center">{cta}</div>
          )
        ) : null}
      </div>
    </section>
  );
}
