import { geolocation } from "@vercel/functions";
import { NextResponse, type NextRequest } from "next/server";

export const runtime = "nodejs";

interface DownloadBody {
  version?: string;
  source?: string;
}

// A download click on olma.app -> fire the os-olma-download trigger.dev task (posts to #olma).
// Best-effort and non-blocking: the actual DMG download is a separate direct link and is never
// affected by this. Called via navigator.sendBeacon from the download CTA.
export async function POST(req: NextRequest) {
  const body = (await req.json().catch(() => ({}))) as DownloadBody;
  const { country } = geolocation(req);

  // Prefer the client-supplied external referrer; fall back to the request Referer (ignoring our own site).
  let source = typeof body.source === "string" ? body.source : undefined;
  if (!source) {
    const referer = req.headers.get("referer");
    if (referer) {
      try {
        const host = new URL(referer).host;
        if (!/(^|\.)olma\.app$/.test(host)) source = host;
      } catch {
        // ignore malformed referer
      }
    }
  }

  const secret = process.env.TRIGGER_SECRET_KEY;
  if (secret) {
    try {
      await fetch("https://api.trigger.dev/api/v1/tasks/os-olma-download/trigger", {
        method: "POST",
        headers: { Authorization: `Bearer ${secret}`, "Content-Type": "application/json" },
        body: JSON.stringify({
          payload: { version: body.version, country, source },
        }),
      });
    } catch (err) {
      console.error("olma_download_notify_failed", err);
    }
  } else {
    console.warn("olma_download_notify_skipped: TRIGGER_SECRET_KEY not set");
  }

  return new NextResponse(null, { status: 204 });
}
