import * as React from "react";
import { cn } from "@/lib/utils";

// Customer-story card, modelled on Frontify's: a portrait media tile with a
// brand watermark and a circular ↗ affordance, then name + role below. The whole
// card links to the story when `href` is set. Falls back to an initials tile
// when no `src`, and to a text wordmark when no `logoSrc`, so layouts hold up
// before real media/logos land.
export type Person = {
  name: string;
  role: string;
  src?: string;
  alt?: string;
  href?: string;
  logoSrc?: string;
  brand?: string;
};

export function PersonCard({
  name,
  role,
  src,
  alt,
  href,
  logoSrc,
  brand,
  className,
}: Person & { className?: string }) {
  const Wrapper = href ? "a" : "div";
  const wrapperProps = href
    ? { href, "aria-label": `${name} — ${role}` }
    : {};

  return (
    <figure className={cn("flex flex-col", className)}>
      <Wrapper
        {...wrapperProps}
        className="group relative block aspect-[3/4] overflow-hidden rounded-2xl bg-secondary"
      >
        {src ? (
          // eslint-disable-next-line @next/next/no-img-element
          <img
            src={src}
            alt={alt ?? name}
            loading="lazy"
            className="h-full w-full object-cover transition-transform duration-[600ms] ease-out group-hover:scale-[1.04]"
          />
        ) : (
          <InitialsFallback name={name} />
        )}

        {/* Brand watermark, bottom-left */}
        {(logoSrc || brand) && (
          <div className="absolute bottom-4 left-4 right-4 flex items-end">
            {logoSrc ? (
              // eslint-disable-next-line @next/next/no-img-element
              <img
                src={logoSrc}
                alt=""
                aria-hidden="true"
                className="h-5 w-auto max-w-[60%] object-contain drop-shadow"
              />
            ) : (
              <span className="text-[15px] font-semibold tracking-tight text-white/95 drop-shadow">
                {brand}
              </span>
            )}
          </div>
        )}

        {/* Circular ↗ affordance, top-right */}
        {href && <ArrowBadge />}
      </Wrapper>

      <figcaption className="mt-4">
        <p className="text-[15px] font-semibold leading-snug text-foreground">
          {name}
        </p>
        <p className="mt-1 text-[15px] font-medium leading-snug text-muted-foreground text-pretty">
          {role}
        </p>
      </figcaption>
    </figure>
  );
}

// Responsive layout for a set of PersonCards — 4-up on desktop, collapsing to
// 2 then 1. Pass `people` for the common case, or `children` to compose freely.
export function PersonGrid({
  people,
  children,
  className,
}: {
  people?: Person[];
  children?: React.ReactNode;
  className?: string;
}) {
  return (
    <div
      className={cn(
        "grid grid-cols-1 gap-x-6 gap-y-10 sm:grid-cols-2 lg:grid-cols-4",
        className
      )}
    >
      {children ?? people?.map((p) => <PersonCard key={p.name} {...p} />)}
    </div>
  );
}

// Frontify's circular arrow: ivory disc (= page bg) with a dark ↗ glyph. Uses
// theme tokens so it inverts in dark mode. Nudges on hover.
function ArrowBadge() {
  return (
    <span className="pointer-events-none absolute right-3 top-3 block">
      <svg
        width="40"
        height="40"
        viewBox="0 0 42 42"
        fill="none"
        aria-hidden="true"
        className="transition-transform duration-300 ease-out group-hover:translate-x-0.5 group-hover:-translate-y-0.5"
      >
        <circle cx="21" cy="21" r="20.625" fill="var(--color-bg)" />
        <path
          d="M27.0908 24.2734C27.0908 24.6876 26.755 25.0234 26.3408 25.0234C25.9266 25.0234 25.5908 24.6876 25.5908 24.2734V17.834L15.9694 27.4554C15.6766 27.7483 15.2017 27.7483 14.9088 27.4554C14.6159 27.1625 14.6159 26.6876 14.9088 26.3947L24.5301 16.7734L18.0956 16.7734L18.0915 16.7734L18.0908 16.0234L18.0908 16.7734C17.6766 16.7734 17.3408 16.4376 17.3408 16.0234C17.3408 15.6092 17.6766 15.2734 18.0908 15.2734H18.0946L27.0908 15.2734L27.0908 24.2734Z"
          fill="var(--color-fg)"
        />
      </svg>
    </span>
  );
}

function InitialsFallback({ name }: { name: string }) {
  const initials = name
    .split(" ")
    .filter(Boolean)
    .slice(0, 2)
    .map((part) => part[0]?.toUpperCase() ?? "")
    .join("");

  // Theme-independent dark tile — a stand-in for media (which is typically a
  // darkish photo/video), so the white brand watermark + arrow stay legible.
  return (
    <div
      aria-hidden="true"
      className="flex h-full w-full items-center justify-center bg-gradient-to-br from-neutral-600 to-neutral-900"
    >
      <span className="text-4xl font-semibold text-white/55">{initials}</span>
    </div>
  );
}
