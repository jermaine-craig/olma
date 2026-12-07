import { NextResponse, type NextRequest } from "next/server";
import { MIN_SUBMIT_TIME_MS, clientIp, isRateLimited, isValidEmail } from "@/lib/waitlist/spam";
import {
  type FeedbackSubmission,
  type IntegrationResult,
  cleanMessage,
  cleanMeta,
  normaliseSentiment,
  normaliseSource,
  normaliseType,
} from "@/lib/feedback/types";
import { readSlackConfig, postSlackFeedback } from "@/lib/feedback/slack";
import { readNotionConfig, createNotionFeedbackRow } from "@/lib/feedback/notion";

interface FeedbackBody {
  type?: string;
  message?: string;
  email?: string;
  sentiment?: number;
  source?: string;
  appVersion?: string;
  os?: string;
  _company?: string;
  _t?: number;
}

export const runtime = "nodejs";

export async function POST(req: NextRequest) {
  const ip = clientIp(req);

  if (isRateLimited(`feedback:${ip}`)) {
    return NextResponse.json(
      { ok: false, error: "rate_limited", message: "Too many requests. Try again in a minute." },
      { status: 429 },
    );
  }

  const body = (await req.json().catch(() => ({}))) as FeedbackBody;

  // Honeypot: hidden field. Fake 200 so a bot can't tell what tripped it.
  if (body._company) {
    console.warn("feedback_honeypot_trip");
    return NextResponse.json({ ok: true });
  }
  if (typeof body._t === "number" && Date.now() - body._t < MIN_SUBMIT_TIME_MS) {
    console.warn("feedback_too_fast", { dtMs: Date.now() - body._t });
    return NextResponse.json({ ok: true });
  }

  const message = cleanMessage(body.message);
  if (!message) {
    return NextResponse.json(
      { ok: false, error: "invalid_message", message: "Please write some feedback first." },
      { status: 400 },
    );
  }

  const email = cleanMeta(body.email);
  if (email && !isValidEmail(email)) {
    return NextResponse.json(
      { ok: false, error: "invalid_email", message: "That email doesn't look right." },
      { status: 400 },
    );
  }

  const submission: FeedbackSubmission = {
    type: normaliseType(body.type),
    message,
    email,
    sentiment: normaliseSentiment(body.sentiment),
    source: normaliseSource(body.source),
    appVersion: cleanMeta(body.appVersion),
    os: cleanMeta(body.os),
  };

  const slack = readSlackConfig();
  const notion = readNotionConfig();
  if (!slack && !notion) {
    console.error("feedback_no_destination_configured");
    return NextResponse.json(
      { ok: false, error: "server_misconfigured", message: "Feedback is offline. Email hi@olma.app." },
      { status: 500 },
    );
  }

  const tasks: Promise<IntegrationResult>[] = [];
  const labels: string[] = [];
  if (slack) {
    tasks.push(postSlackFeedback(slack, submission));
    labels.push("slack");
  }
  if (notion) {
    tasks.push(createNotionFeedbackRow(notion, submission));
    labels.push("notion");
  }

  const results = await Promise.allSettled(tasks);
  let anyOk = false;
  results.forEach((r, i) => {
    if (r.status === "fulfilled" && r.value.ok) {
      anyOk = true;
    } else {
      const status = r.status === "fulfilled" ? r.value.status : 0;
      console.error("feedback_destination_failed", { integration: labels[i], status });
    }
  });

  if (!anyOk) {
    return NextResponse.json(
      { ok: false, error: "delivery_failed", message: "Couldn't send your feedback. Try again?" },
      { status: 502 },
    );
  }

  return NextResponse.json({ ok: true });
}
