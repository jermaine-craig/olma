import { cn } from "@/lib/utils";

// Illustration — a vertical list of languages that rolls upward forever, fading
// out at the top and bottom. Used by the "speak your own language" row.
const LANGUAGES = [
  "English",
  "Español",
  "Français",
  "Deutsch",
  "Português",
  "Italiano",
  "Nederlands",
  "中文",
  "日本語",
  "한국어",
  "العربية",
  "हिन्दी",
];

export function LanguageLoop({ className }: { className?: string }) {
  // Duplicated so a translateY(-50%) loop is seamless.
  const items = [...LANGUAGES, ...LANGUAGES];
  return (
    <div className={cn("relative h-full w-full overflow-hidden", className)}>
      <style>{`
        @keyframes olma-lang-roll { from { transform: translateY(0); } to { transform: translateY(-50%); } }
        @media (prefers-reduced-motion: reduce) { .olma-lang-track { animation: none !important; } }
      `}</style>
      <div
        className="absolute inset-0"
        style={{
          maskImage:
            "linear-gradient(to bottom, transparent, #000 24%, #000 76%, transparent)",
          WebkitMaskImage:
            "linear-gradient(to bottom, transparent, #000 24%, #000 76%, transparent)",
        }}
        aria-hidden="true"
      >
        <ul
          className="olma-lang-track flex flex-col items-center"
          style={{ animation: "olma-lang-roll 16s linear infinite" }}
        >
          {items.map((lang, i) => (
            <li
              key={i}
              className="py-2 text-center text-[clamp(1.125rem,2.4vw,1.625rem)] font-medium leading-tight text-foreground/75"
            >
              {lang}
            </li>
          ))}
        </ul>
      </div>
    </div>
  );
}
