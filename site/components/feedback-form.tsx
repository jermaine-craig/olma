"use client";

import { useEffect, useRef, useState } from "react";
import {
  type FeedbackType,
  type Sentiment,
  TYPE_META,
  SENTIMENT_EMOJI,
} from "@/lib/feedback/types";

type Props = {
  source: "web" | "app";
  appVersion: string | null;
  os: string | null;
  prefillEmail: string | null;
};

type State = { kind: "idle"; error?: string } | { kind: "submitting" };

const TYPE_ORDER: FeedbackType[] = ["bug", "idea", "praise", "other"];
const SENTIMENTS: Sentiment[] = [1, 2, 3, 4];

export function FeedbackForm({ source, appVersion, os, prefillEmail }: Props) {
  const [state, setState] = useState<State>({ kind: "idle" });
  const [type, setType] = useState<FeedbackType>("other");
  const [message, setMessage] = useState("");
  const [email, setEmail] = useState(prefillEmail ?? "");
  const [sentiment, setSentiment] = useState<Sentiment | null>(null);
  const [honeypot, setHoneypot] = useState("");
  const [submitted, setSubmitted] = useState(false);
  const messageRef = useRef<HTMLTextAreaElement>(null);
  const loadedAtRef = useRef<number>(0);

  useEffect(() => {
    loadedAtRef.current = Date.now();
    messageRef.current?.focus({ preventScroll: true });
  }, []);

  const submitting = state.kind === "submitting";

  async function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    const msg = message.trim();
    if (!msg) {
      setState({ kind: "idle", error: "Please write some feedback first." });
      messageRef.current?.focus();
      return;
    }
    setState({ kind: "submitting" });
    try {
      const res = await fetch("/api/feedback", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          type,
          message: msg,
          email: email.trim() || undefined,
          sentiment: sentiment ?? undefined,
          source,
          appVersion: appVersion ?? undefined,
          os: os ?? undefined,
          _company: honeypot,
          _t: loadedAtRef.current,
        }),
      });
      const data = (await res.json().catch(() => ({}))) as { message?: string };
      if (!res.ok) {
        setState({ kind: "idle", error: data.message ?? "Something went wrong. Try again?" });
        return;
      }
      setSubmitted(true);
    } catch {
      setState({ kind: "idle", error: "Network error. Try again?" });
    }
  }

  if (submitted) {
    return (
      <div role="status" aria-live="polite" className="px-6 py-20 text-center md:px-12">
        <h1 className="animate-enter font-serif text-[2rem] font-normal tracking-[-0.01em] text-foreground">
          Thank you. We read every note.
        </h1>
        <p className="animate-enter [animation-delay:80ms] mt-2 text-[1.0625rem] leading-relaxed text-muted-foreground">
          It helps shape what Olma becomes.
        </p>
      </div>
    );
  }

  return (
    <form onSubmit={onSubmit} noValidate aria-busy={submitting}>
      {/* Honeypot */}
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

      {/* Header */}
      <div className="px-6 pb-6 pt-12 text-center md:px-12">
        <h1 className="font-serif text-[clamp(1.75rem,4vw,2.25rem)] font-normal tracking-[-0.01em] text-foreground">
          Help shape Olma
        </h1>
        <p className="text--paragraph-muted mt-2">
          Tell us what&apos;s working, what&apos;s broken, or what you wish it did.
        </p>
      </div>

      {/* Type chips */}
      <div className="flex flex-wrap justify-center gap-2 px-6 pb-7 md:px-12" role="radiogroup" aria-label="Feedback type">
        {TYPE_ORDER.map((t) => {
          const active = type === t;
          return (
            <button
              key={t}
              type="button"
              role="radio"
              aria-checked={active}
              onClick={() => setType(t)}
              className={
                "inline-flex h-9 items-center gap-1.5 rounded-full border px-4 text-[14px] font-normal transition-colors duration-150 " +
                (active
                  ? "border-[hsl(var(--foreground)/0.24)] bg-[hsl(var(--foreground)/0.1)] text-foreground"
                  : "border-[hsl(var(--foreground)/0.12)] text-muted-foreground hover:text-foreground")
              }
            >
              <span aria-hidden="true">{TYPE_META[t].emoji}</span>
              {TYPE_META[t].label}
            </button>
          );
        })}
      </div>

      {/* Message — full-width square cell whose edges meet the rails */}
      <div className="border-y border-border transition-colors focus-within:bg-foreground/[0.03]">
        <label htmlFor="message" className="sr-only">Your feedback</label>
        <textarea
          ref={messageRef}
          id="message"
          name="message"
          required
          maxLength={4000}
          rows={6}
          placeholder="What's working, what's broken, or what you wish it did…"
          value={message}
          onChange={(e) => setMessage(e.target.value)}
          className="w-full resize-y rounded-none bg-transparent px-6 py-4 text-[15px] font-normal leading-relaxed text-foreground placeholder:text-[var(--color-input-placeholder)] outline-none md:px-12"
        />
      </div>

      {/* Email — full-width square cell */}
      <div className="border-b border-border transition-colors focus-within:bg-foreground/[0.03]">
        <label htmlFor="email" className="sr-only">Email (optional)</label>
        <input
          id="email"
          name="email"
          type="email"
          inputMode="email"
          autoComplete="email"
          placeholder="Email (optional, so we can reply)"
          value={email}
          onChange={(e) => setEmail(e.target.value)}
          className="h-14 w-full rounded-none bg-transparent px-6 text-[15px] font-normal leading-none text-foreground placeholder:text-[var(--color-input-placeholder)] outline-none md:px-12"
        />
      </div>

      {/* Sentiment + submit */}
      <div className="flex flex-col items-center gap-5 px-6 py-8 md:px-12">
        <div className="flex items-center justify-center gap-3 text-[13px] text-muted-foreground">
          <span>How&apos;s Olma so far?</span>
          <div className="flex gap-1.5" role="radiogroup" aria-label="Sentiment">
            {SENTIMENTS.map((s) => {
              const active = sentiment === s;
              return (
                <button
                  key={s}
                  type="button"
                  role="radio"
                  aria-checked={active}
                  aria-label={`Rating ${s} of 4`}
                  onClick={() => setSentiment(active ? null : s)}
                  className={
                    "inline-flex h-8 w-8 items-center justify-center rounded-full text-[18px] transition-[transform,background-color] duration-150 " +
                    (active ? "scale-110 bg-[hsl(var(--foreground)/0.1)]" : "opacity-60 hover:opacity-100")
                  }
                >
                  <span aria-hidden="true">{SENTIMENT_EMOJI[s]}</span>
                </button>
              );
            })}
          </div>
        </div>

        <button
          type="submit"
          disabled={submitting}
          className="inline-flex h-12 items-center justify-center gap-2 rounded-full bg-[var(--color-cta)] px-7 text-[15px] font-normal leading-tight text-[var(--color-cta-fg)] transition-[filter,transform] duration-150 hover:not-disabled:brightness-[1.15] active:not-disabled:scale-[0.995] disabled:cursor-not-allowed"
        >
          {submitting ? (
            <>
              <span className="inline-flex">
                <svg className="size-4 animate-spin" viewBox="0 0 24 24" fill="none" aria-hidden="true">
                  <path d="M22 12a10 10 0 0 0-10-10" stroke="currentColor" strokeWidth="3" strokeLinecap="round" />
                </svg>
              </span>
              <span>Sending…</span>
            </>
          ) : (
            "Send feedback"
          )}
        </button>

        <p
          className={`min-h-[1.25rem] text-center text-sm leading-snug ${state.kind === "idle" && state.error ? "text-[var(--color-error)]" : "text-muted-foreground"}`}
          role="alert"
          aria-live="assertive"
        >
          {state.kind === "idle" ? state.error ?? "" : ""}
        </p>
      </div>
    </form>
  );
}
