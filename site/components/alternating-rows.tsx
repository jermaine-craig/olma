import { cn } from "@/lib/utils";
import { Eyebrow, ChevronRight } from "@/components/block-primitives";
import { EveryApp } from "@/components/every-app";
import { OnDevice } from "@/components/on-device";
import { ModeNotepad } from "@/components/mode-notepad";
import { LanguageLoop } from "@/components/language-loop";
import { SpellingFix } from "@/components/spelling-fix";
import { ShortcutKeys } from "@/components/shortcut-keys";

// Block 7 — alternating media + text rows (zig-zag), as a bordered editorial
// list. Every row is the same height, separated by hairlines; a programmatic
// illustration bleeds full-height flush to those lines, side flipping each row.
// Stacks image-on-top on mobile. Eyebrow and "Learn more" are opt-in (off by
// default). Secondary, nice-to-know features.
const ROWS = [
  {
    eyebrow: "Anywhere",
    title: "Works in every app",
    desc: "Dictate into any text field on your Mac, from email and Slack to notes, docs and search bars. If you can type there, you can talk there.",
    art: <EveryApp />,
  },
  {
    eyebrow: "Privacy",
    title: "Private by default",
    desc: "Your voice is transcribed right on your Mac. No audio is uploaded, nothing is kept on a server, and it keeps working with no connection.",
    art: <OnDevice />,
  },
  {
    eyebrow: "Modes",
    title: "A mode for every moment",
    desc: "Switch modes and the same words come out shaped to fit, whether that is a tidy email, a quick note or a casual message.",
    art: <ModeNotepad />,
  },
  {
    eyebrow: "Languages",
    title: "Speak in your own language",
    desc: "Olma understands more than 25 languages, so you can dictate in the one you think in and still get clean, tidy text.",
    art: <LanguageLoop />,
  },
  {
    eyebrow: "Vocabulary",
    title: "Your words, spelled your way",
    desc: "Teach Olma the names, brands and jargon you use often, and it will get them right every time instead of guessing.",
    art: <SpellingFix />,
  },
  {
    eyebrow: "Shortcut",
    title: "Trigger it however suits you",
    desc: "Pick your own shortcut and choose tap to start and stop, or hold to talk and release when you are done.",
    art: <ShortcutKeys />,
  },
];

export function AlternatingRows({
  className,
  showEyebrow = false,
  showLink = false,
}: {
  className?: string;
  showEyebrow?: boolean;
  showLink?: boolean;
}) {
  return (
    <section className={cn("flex flex-col border-t border-border", className)}>
      {ROWS.map((row, i) => {
        const flip = i % 2 === 1;
        return (
          <article
            key={row.title}
            className={cn(
              "grid grid-cols-1 lg:h-[clamp(220px,26vw,300px)] lg:grid-cols-2",
              // No divider under the final row.
              i < ROWS.length - 1 && "border-b border-border"
            )}
          >
            {/* Illustration — bleeds full-height, flush to the row hairlines */}
            <div
              className={cn(
                "relative overflow-hidden border-border bg-background lg:row-start-1 lg:mt-0 lg:h-full",
                // Row 0 (works-in-every-app) holds a taller illustration (pill above
                // a doc), so it gets a taller band on mobile so nothing clips.
                i === 0 ? "mt-12 h-64" : "mt-12 h-48",
                flip ? "lg:col-start-2 lg:border-l" : "lg:col-start-1"
              )}
            >
              {row.art}
            </div>

            {/* Text — vertically centred in the band, padded off the rails */}
            <div
              className={cn(
                // Divider always sits on the left edge of the right column, so
                // it lands on the same pixel on every row (no 1px flip-zigzag).
                "flex flex-col items-center justify-center border-border px-6 py-[52px] text-center lg:row-start-1 lg:px-10 lg:py-10",
                flip ? "lg:col-start-1" : "lg:col-start-2 lg:border-l"
              )}
            >
              {showEyebrow ? <Eyebrow>{row.eyebrow}</Eyebrow> : null}
              <h3
                className={cn(
                  // Match the description's size + weight (title differs by colour only).
                  "text-base font-normal leading-[var(--leading-normal)] text-foreground text-balance",
                  showEyebrow && "mt-5"
                )}
              >
                {row.title}
              </h3>
              <p className="text--paragraph-muted mt-4 max-w-[52ch]">
                {row.desc}
              </p>
              {showLink ? (
                <a
                  href="#"
                  className="group mt-6 inline-flex items-center gap-1.5 text-[0.95rem] font-medium text-foreground"
                >
                  Learn more
                  <ChevronRight className="transition-transform group-hover:translate-x-0.5" />
                </a>
              ) : null}
            </div>
          </article>
        );
      })}
    </section>
  );
}
