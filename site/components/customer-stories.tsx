"use client";

import { useRef } from "react";

// Customer-stories section, modelled on Frontify's: clean poster by default,
// video plays on hover (desktop), white brand-logo watermark overlay, name +
// role below. No own background — it sits on the theme surface and uses the
// design-system foreground tokens, so it works in light and dark. Inter at
// light weights.
//
// NOTE: videos/posters/logos under /frontify-demo are Frontify's assets, pulled
// for this internal study and gitignored — replace before anything public.

type Story = {
  name: string;
  role: string;
  href: string;
  poster: string;
  video: string;
  logo: string;
};

const STORIES: Story[] = [
  {
    name: "Shayla Love",
    role: "Senior Executive Producer at Uber",
    href: "https://www.frontify.com/en/customer-stories/frontify-for-uber",
    poster: "/frontify-demo/uber-poster.jpg",
    video: "/frontify-demo/uber.mp4",
    logo: "/frontify-demo/uber.svg",
  },
  {
    name: "Rishaad Sacoor",
    role: "Senior Manager Brand Strategy at Kia",
    href: "https://www.frontify.com/en/customer-stories/frontify-for-kia",
    poster: "/frontify-demo/kia-poster.jpg",
    video: "/frontify-demo/kia.mp4",
    logo: "/frontify-demo/kia.svg",
  },
  {
    name: "Kim Gustafsson",
    role: "Digital Brand Lead at Alfa Laval",
    href: "https://www.frontify.com/en/customer-stories/frontify-for-alfa-laval",
    poster: "/frontify-demo/alfa-poster.jpg",
    video: "/frontify-demo/alfa.mp4",
    logo: "/frontify-demo/alfa.svg",
  },
  {
    name: "Andre Le Masurier",
    role: "Global Head of Brand and Creative at Skyscanner",
    href: "https://www.frontify.com/en/customer-stories/frontify-for-skyscanner",
    poster: "/frontify-demo/skyscanner-poster.png",
    video: "/frontify-demo/skyscanner.mp4",
    logo: "/frontify-demo/skyscanner.svg",
  },
];

export function CustomerStories({
  heading = "Built for the world’s leading brands",
}: {
  heading?: string;
}) {
  return (
    <section className="w-full text-foreground">
      <div className="mx-auto w-full max-w-[var(--container-max)] px-6 py-16 sm:py-20">
        {heading && (
          <h2 className="mb-10 max-w-[18ch] text-[clamp(1.75rem,3.4vw,2.5rem)] font-medium leading-[1.1] tracking-[-0.02em] text-balance">
            {heading}
          </h2>
        )}

        <div className="grid grid-cols-2 gap-x-6 gap-y-10 lg:grid-cols-4">
          {STORIES.map((s) => (
            <StoryCard key={s.name} {...s} />
          ))}
        </div>
      </div>
    </section>
  );
}

function StoryCard({ name, role, href, poster, video, logo }: Story) {
  const videoRef = useRef<HTMLVideoElement>(null);

  const play = () => {
    const v = videoRef.current;
    if (!v) return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    v.play().catch(() => {});
  };
  const stop = () => {
    const v = videoRef.current;
    if (!v) return;
    v.pause();
    v.currentTime = 0;
  };

  return (
    <a
      href={href}
      target="_blank"
      rel="noreferrer"
      aria-label={`${name} — ${role}`}
      className="group block"
      onMouseEnter={play}
      onMouseLeave={stop}
      onFocus={play}
      onBlur={stop}
    >
      <div className="relative aspect-[3/4] overflow-hidden rounded-2xl bg-[#111110]">
        <video
          ref={videoRef}
          poster={poster}
          src={video}
          muted
          loop
          playsInline
          preload="metadata"
          className="absolute inset-0 h-full w-full object-cover"
        />

        {/* Brand watermark */}
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img
          src={logo}
          alt=""
          aria-hidden="true"
          className="absolute bottom-5 left-1/2 h-7 w-auto max-w-[62%] -translate-x-1/2 object-contain opacity-90 drop-shadow-[0_1px_4px_rgba(0,0,0,0.35)] [filter:brightness(0)_invert(1)]"
        />

      </div>

      <p className="mt-4 text-[17px] font-normal leading-[1.3] text-foreground">
        {name}
      </p>
      <p className="text--paragraph-muted mt-1">{role}</p>
    </a>
  );
}
