import Link from "next/link";
import { Logo } from "./logo";

// Persistent top-left brand mark, shared by the home page and the legal pages.
// Uses the vector <Logo> (currentColor) so it stays crisp at any size and
// doesn't go through next/image optimisation.
export function SiteHeader() {
  return (
    <header className="px-6 pt-10 pb-2">
      <Link
        href="/"
        aria-label="Olma home"
        className="inline-block text-[var(--color-fg)] transition-opacity duration-150 hover:opacity-70"
      >
        <Logo className="h-9 w-9" />
      </Link>
    </header>
  );
}
