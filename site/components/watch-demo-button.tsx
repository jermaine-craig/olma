"use client";

import { useEffect, useState } from "react";
import { createPortal } from "react-dom";
import { cn } from "@/lib/utils";
import { DemoEmbed } from "@/components/demo-embed";

const SIZES = {
  sm: "h-11 px-5",
  default: "h-12 px-7",
  lg: "h-13 px-9",
} as const;

// Secondary CTA that opens the demo film in a modal. Pairs visually with the
// primary (filled) CtaButton: same pill shape and heights, but an outline style.
export function WatchDemoButton({
  size = "default",
  label = "Watch demo",
  className,
}: {
  size?: keyof typeof SIZES;
  label?: string;
  className?: string;
}) {
  const [open, setOpen] = useState(false);
  return (
    <>
      <button
        type="button"
        onClick={() => setOpen(true)}
        className={cn(
          "inline-flex items-center justify-center gap-2 whitespace-nowrap rounded-full text-[0.875rem] font-normal",
          "border border-foreground/20 text-foreground/85",
          "transition-[opacity,transform,background-color] duration-150 hover:bg-foreground/5 active:scale-[0.99]",
          "focus-visible:outline-none focus-visible:ring-[length:var(--ring-width)] focus-visible:ring-ring",
          SIZES[size],
          className
        )}
      >
        <PlayIcon />
        {label}
      </button>
      <DemoVideoModal open={open} onClose={() => setOpen(false)} />
    </>
  );
}

function DemoVideoModal({ open, onClose }: { open: boolean; onClose: () => void }) {
  const [mounted, setMounted] = useState(false);

  useEffect(() => setMounted(true), []);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && onClose();
    document.addEventListener("keydown", onKey);
    const prevOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    return () => {
      document.removeEventListener("keydown", onKey);
      document.body.style.overflow = prevOverflow;
    };
  }, [open, onClose]);

  if (!open || !mounted) return null;

  return createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-label="Olma demo"
      onClick={onClose}
      className="fixed inset-0 z-[200] flex items-center justify-center bg-black/75 p-4 backdrop-blur-sm sm:p-8 animate-fade-in"
    >
      <div className="relative w-full max-w-[1120px]" onClick={(e) => e.stopPropagation()}>
        {/* the live studio scene, click-to-play with sound */}
        <DemoEmbed />
        <button
          type="button"
          onClick={onClose}
          aria-label="Close"
          className="absolute -right-2 -top-2 z-10 flex h-9 w-9 items-center justify-center rounded-full bg-white text-black shadow-lg transition-transform hover:scale-105 sm:-right-4 sm:-top-4"
        >
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round">
            <path d="M18 6 6 18M6 6l12 12" />
          </svg>
        </button>
      </div>
    </div>,
    document.body
  );
}

function PlayIcon() {
  return (
    <svg width="13" height="13" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
      <path d="M8 5v14l11-7z" />
    </svg>
  );
}
