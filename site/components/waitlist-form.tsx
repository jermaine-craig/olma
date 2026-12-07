"use client";

import { useState, useRef, useEffect } from "react";

type State =
  | { kind: "idle"; error?: string }
  | { kind: "submitting" };

type Props = {
  onSuccess: (email: string) => void;
  submitLabel?: string;
};

export function WaitlistForm({ onSuccess, submitLabel = "Join the waitlist" }: Props) {
  const [state, setState] = useState<State>({ kind: "idle" });
  const [firstName, setFirstName] = useState("");
  const [email, setEmail] = useState("");
  const [honeypot, setHoneypot] = useState("");
  const firstNameRef = useRef<HTMLInputElement>(null);
  const emailRef = useRef<HTMLInputElement>(null);
  const loadedAtRef = useRef<number>(0);

  useEffect(() => {
    loadedAtRef.current = Date.now();
  }, []);

  const submitting = state.kind === "submitting";

  async function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    const name = firstName.trim();
    const mail = email.trim();
    if (!name) {
      setState({ kind: "idle", error: "Please enter your first name." });
      firstNameRef.current?.focus();
      return;
    }
    if (!mail || mail.indexOf("@") === -1) {
      setState({ kind: "idle", error: "Please enter a valid email." });
      emailRef.current?.focus();
      return;
    }
    setState({ kind: "submitting" });
    try {
      const res = await fetch("/api/waitlist", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          firstName: name,
          email: mail,
          _company: honeypot,
          _t: loadedAtRef.current,
        }),
      });
      const data = (await res.json().catch(() => ({}))) as { message?: string };
      if (!res.ok) {
        setState({ kind: "idle", error: data.message ?? "Something went wrong. Try again?" });
        return;
      }
      onSuccess(mail);
    } catch {
      setState({ kind: "idle", error: "Network error. Try again?" });
    }
  }

  return (
    <form
      onSubmit={onSubmit}
      className="flex flex-col gap-3"
      noValidate
      autoComplete="on"
      aria-busy={submitting}
    >
      {/* Honeypot: hidden from humans, filled by naïve bots. */}
      <div className="absolute -left-[9999px] h-px w-px overflow-hidden" aria-hidden="true">
        <label htmlFor="_company">Company</label>
        <input
          type="text"
          id="_company"
          name="_company"
          tabIndex={-1}
          autoComplete="off"
          value={honeypot}
          onChange={(e) => setHoneypot(e.target.value)}
        />
      </div>

      <div className="animate-enter [animation-delay:400ms] rounded-[var(--radius-input)] border border-[hsl(var(--foreground)/0.1)] bg-[var(--color-input-bg)] transition-[box-shadow,border-color] duration-150 focus-within:border-[hsl(var(--foreground)/0.28)] focus-within:shadow-[0_0_0_2px_hsl(var(--foreground)/0.18)]">
        <label htmlFor="firstName" className="sr-only">First name</label>
        <input
          ref={firstNameRef}
          id="firstName"
          name="firstName"
          type="text"
          autoComplete="given-name"
          placeholder="First name"
          required
          maxLength={100}
          value={firstName}
          onChange={(e) => setFirstName(e.target.value)}
          className="h-12 w-full bg-transparent px-4 text-[15px] font-medium leading-none text-[var(--color-fg)] placeholder:text-[var(--color-input-placeholder)] outline-none"
        />
      </div>
      <div className="animate-enter [animation-delay:430ms] rounded-[var(--radius-input)] border border-[hsl(var(--foreground)/0.1)] bg-[var(--color-input-bg)] transition-[box-shadow,border-color] duration-150 focus-within:border-[hsl(var(--foreground)/0.28)] focus-within:shadow-[0_0_0_2px_hsl(var(--foreground)/0.18)]">
        <label htmlFor="email" className="sr-only">Email address</label>
        <input
          ref={emailRef}
          id="email"
          name="email"
          type="email"
          inputMode="email"
          autoComplete="email"
          placeholder="Email address"
          required
          value={email}
          onChange={(e) => setEmail(e.target.value)}
          className="h-12 w-full bg-transparent px-4 text-[15px] font-medium leading-none text-[var(--color-fg)] placeholder:text-[var(--color-input-placeholder)] outline-none"
        />
      </div>

      <button
        type="submit"
        disabled={submitting}
        className="animate-enter [animation-delay:470ms] mt-2 inline-flex h-12 items-center justify-center gap-2 self-center rounded-full bg-[var(--color-cta)] px-7 text-[0.875rem] font-normal text-[var(--color-cta-fg)] transition-[opacity,transform] duration-150 hover:not-disabled:opacity-90 active:not-disabled:scale-[0.99] disabled:cursor-not-allowed disabled:opacity-50"
      >
        {submitting ? (
          <>
            <span className="inline-flex animate-spinner-enter">
              <svg
                className="size-4 animate-spin"
                viewBox="0 0 24 24"
                fill="none"
                aria-hidden="true"
              >
                <path d="M22 12a10 10 0 0 0-10-10" stroke="currentColor" strokeWidth="3" strokeLinecap="round" />
              </svg>
            </span>
            <span>Joining…</span>
          </>
        ) : (
          submitLabel
        )}
      </button>

      <p
        className={`min-h-[1.25rem] text-center text-sm leading-snug ${state.kind === "idle" && state.error ? "text-[var(--color-error)]" : "text-[var(--color-muted)]"}`}
        role="alert"
        aria-live="assertive"
      >
        {state.kind === "idle" ? state.error ?? "" : ""}
      </p>
    </form>
  );
}
