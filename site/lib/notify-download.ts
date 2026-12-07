// Fire-and-forget ping so a download click posts to #olma (via /api/download ->
// the os-olma-download trigger.dev task). Uses sendBeacon so it survives even if
// the click triggers navigation. Best-effort: never throws, never blocks the download.
export function notifyDownload(version: string): void {
  try {
    let source: string | undefined;
    if (typeof document !== "undefined" && document.referrer) {
      const host = new URL(document.referrer).host;
      if (!/(^|\.)olma\.app$/.test(host)) source = host; // ignore our own site as a source
    }
    const body = new Blob([JSON.stringify({ version, source })], { type: "application/json" });
    navigator.sendBeacon("/api/download", body);
  } catch {
    // ignore — the actual download is a separate direct link and must not be affected
  }
}
