"use client";

import { useState } from "react";
import { cn } from "@/lib/utils";
import { WaitlistForm } from "@/components/waitlist-form";
import { useBetaDrawer } from "@/components/beta-drawer-provider";

// Right-side drawer holding the join-beta flow. Opened by the "Join Beta" CTAs
// via the BetaDrawer context.
export function BetaDrawer() {
  const { isOpen, close } = useBetaDrawer();
  const [joinedEmail, setJoinedEmail] = useState<string | null>(null);

  return (
    <>
      {/* Backdrop */}
      <div
        aria-hidden="true"
        onClick={close}
        className={cn(
          "fixed inset-0 z-50 bg-black/40 transition-opacity duration-300",
          isOpen ? "opacity-100" : "pointer-events-none opacity-0"
        )}
      />

      {/* Panel */}
      <aside
        role="dialog"
        aria-modal="true"
        aria-label="Join the Olma beta"
        className={cn(
          "fixed inset-y-0 right-0 z-50 flex w-full max-w-md flex-col border-l border-border bg-card text-foreground transition-transform duration-300 ease-out",
          isOpen ? "translate-x-0" : "translate-x-full"
        )}
      >
        <header className="flex items-center justify-end px-6 py-5">
          <button
            type="button"
            onClick={close}
            aria-label="Close"
            className="flex h-8 w-8 items-center justify-center rounded-full text-muted-foreground transition-colors hover:bg-foreground/5 hover:text-foreground"
          >
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" aria-hidden="true">
              <path d="M6 6l12 12M18 6L6 18" />
            </svg>
          </button>
        </header>

        <div className="flex-1 overflow-y-auto px-6 py-8">
          {joinedEmail ? (
            <div className="text-center">
              <h2 className="font-serif text-[1.75rem] font-medium leading-snug text-foreground">
                You&apos;re on the list.
              </h2>
              <p className="text--paragraph-muted mt-2">
                We&apos;ll email {joinedEmail} the moment your beta spot opens up.
              </p>
            </div>
          ) : (
            <div>
              <div className="text-center">
                <h2 className="font-serif text-[1.75rem] font-medium leading-snug text-foreground">
                  Get early access
                </h2>
                <p className="text--paragraph-muted mb-7 mt-2">
                  Olma is in private beta. Drop your details and we&apos;ll let
                  you in as spots open.
                </p>
              </div>
              <WaitlistForm submitLabel="Join the beta" onSuccess={setJoinedEmail} />
            </div>
          )}
        </div>
      </aside>
    </>
  );
}
