import { NextResponse, type NextRequest } from "next/server";
import { readLoopsConfig, upsertLoopsContact } from "@/lib/waitlist/loops";
import {
  MIN_SUBMIT_TIME_MS,
  clientIp,
  isRateLimited,
  isValidEmail,
  sanitiseFirstName,
} from "@/lib/waitlist/spam";

interface WaitlistBody {
  firstName?: string;
  email?: string;
  /// Where the signup came from. "App" = in-app onboarding (no name field),
  /// anything else = the website waitlist form. Whitelisted server-side.
  source?: string;
  _company?: string;
  _t?: number;
}

export const runtime = "nodejs";

// Forward an in-app ("App") signup to the Stage webhook, which triggers the
// os-loops-subscriber task (adds to Loops + posts "New subscriber" to #olma). The shared
// secret stays server-side; it is never shipped in the macOS app.
async function forwardAppSignup(email: string): Promise<NextResponse> {
  const url = process.env.OLMA_SUBSCRIBER_WEBHOOK_URL;
  const secret = process.env.OLMA_WEBHOOK_SECRET;
  if (!url || !secret) {
    console.error("waitlist_app_forward_misconfigured");
    return NextResponse.json(
      { ok: false, error: "server_misconfigured", message: "Sign-up is offline. Email hi@olma.app." },
      { status: 500 },
    );
  }
  try {
    const res = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-webhook-secret": secret },
      body: JSON.stringify({ email, source: "App" }),
      // Bound the wait so a slow or hung Stage fails fast (the catch below maps
      // an abort to the same 502 as any other forward failure).
      signal: AbortSignal.timeout(8000),
    });
    if (!res.ok) {
      console.error("waitlist_app_forward_error", { status: res.status });
      return NextResponse.json(
        { ok: false, error: "forward_error", message: "Couldn't save your email. Try again?" },
        { status: 502 },
      );
    }
  } catch {
    console.error("waitlist_app_forward_throw");
    return NextResponse.json(
      { ok: false, error: "forward_error", message: "Couldn't save your email. Try again?" },
      { status: 502 },
    );
  }
  return NextResponse.json({ ok: true });
}

export async function POST(req: NextRequest) {
  const ip = clientIp(req);

  if (isRateLimited(`waitlist:${ip}`)) {
    return NextResponse.json(
      { ok: false, error: "rate_limited", message: "Too many requests. Try again in a minute." },
      { status: 429 },
    );
  }

  const body = (await req.json().catch(() => ({}))) as WaitlistBody;

  // Honeypot: hidden field. Bots fill it; humans don't. Return a fake 200 so
  // the bot can't tell what tripped them.
  if (body._company) {
    console.warn("waitlist_honeypot_trip");
    return NextResponse.json({ ok: true });
  }

  // Min submit time: a human can't read + type two fields in under 2 seconds.
  if (typeof body._t === "number" && Date.now() - body._t < MIN_SUBMIT_TIME_MS) {
    console.warn("waitlist_too_fast", { dtMs: Date.now() - body._t });
    return NextResponse.json({ ok: true });
  }

  const firstName = sanitiseFirstName(body.firstName ?? "");
  const email = (body.email ?? "").trim().toLowerCase();
  // Whitelist the source so a caller can't write arbitrary values downstream.
  const source = body.source === "App" ? "App" : "Beta";

  // The website form collects a first name; the in-app capture doesn't, so only
  // require it for website signups.
  if (source === "Beta" && !firstName) {
    return NextResponse.json(
      { ok: false, error: "invalid_name", message: "Please enter your first name." },
      { status: 400 },
    );
  }
  if (!isValidEmail(email)) {
    return NextResponse.json(
      { ok: false, error: "invalid_email", message: "Please enter a valid email." },
      { status: 400 },
    );
  }

  // In-app onboarding signups route through the trigger.dev task via Stage; the task
  // owns the Loops write and the #olma notification.
  if (source === "App") {
    return forwardAppSignup(email);
  }

  // Website waitlist form: synchronous Loops write with inline feedback.
  const cfg = readLoopsConfig();
  if (!cfg) {
    console.error("waitlist_loops_config_missing");
    return NextResponse.json(
      {
        ok: false,
        error: "server_misconfigured",
        message: "Waiting list is offline. Email hi@olma.app.",
      },
      { status: 500 },
    );
  }

  const result = await upsertLoopsContact(cfg, { firstName, email, source });
  if (!result.ok) {
    console.error("waitlist_loops_error", { status: result.status });
    return NextResponse.json(
      { ok: false, error: "loops_error", message: "Couldn't save your email. Try again?" },
      { status: 502 },
    );
  }

  return NextResponse.json({ ok: true });
}
