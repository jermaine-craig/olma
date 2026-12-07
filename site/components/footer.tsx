export function Footer() {
  return (
    <footer className="animate-enter [animation-delay:540ms] px-6 py-16 text-center text-[13px] leading-snug text-[var(--color-muted)]">
      <div className="flex flex-wrap items-center justify-center gap-x-5 gap-y-2">
        <FooterLink href="mailto:hey@other-shapes.com">Contact</FooterLink>
        <FooterLink href="/changelog">Changelog</FooterLink>
        <FooterLink href="/feedback">Feedback</FooterLink>
        <FooterLink href="/privacy">Privacy</FooterLink>
        <FooterLink href="/terms">Terms</FooterLink>
        <span>© {new Date().getFullYear()}</span>
      </div>
    </footer>
  );
}

function FooterLink({ href, children }: { href: string; children: React.ReactNode }) {
  return (
    <a
      href={href}
      className="transition-colors duration-150 hover:text-[var(--color-fg)]"
    >
      {children}
    </a>
  );
}
