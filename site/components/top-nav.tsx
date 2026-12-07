import { cn } from "@/lib/utils";
import { VolumeLogo } from "@/components/volume-logo";
import { Button } from "@/components/ui/button";
import { CtaButton } from "@/components/cta-button";

// Header: secondary link (left) · centred mark · CTA (right).
export function TopNav({
  className,
  navLabel = "Changelog",
  navHref = "/changelog",
  ctaLabel = "Talk to us",
  ctaHref,
  cta,
}: {
  className?: string;
  navLabel?: string;
  navHref?: string;
  ctaLabel?: string;
  ctaHref?: string;
  cta?: React.ReactNode;
}) {
  return (
    <header className={className}>
      <div className="relative mx-auto flex w-full max-w-[var(--container-max)] items-center justify-between px-6 py-6 md:px-12 md:py-10">
        <Button variant="secondary" size="sm" asChild className="hidden md:inline-flex">
          <a href={navHref}>{navLabel}</a>
        </Button>

        <a
          href="/"
          aria-label="Home"
          className="flex items-center text-foreground md:absolute md:left-1/2 md:-translate-x-1/2"
        >
          <VolumeLogo size={40} color="hsl(var(--foreground))" />
        </a>

        {cta ??
          (ctaHref ? (
            <CtaButton size="sm" label={ctaLabel} href={ctaHref} />
          ) : (
            <CtaButton size="sm" label={ctaLabel} />
          ))}
      </div>
    </header>
  );
}
