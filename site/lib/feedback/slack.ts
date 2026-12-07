import { type FeedbackSubmission, type IntegrationResult, TYPE_META, SENTIMENT_EMOJI } from "./types";

export interface SlackConfig {
  webhookUrl: string;
}

export function readSlackConfig(): SlackConfig | null {
  const webhookUrl = process.env.SLACK_FEEDBACK_WEBHOOK_URL?.trim();
  if (!webhookUrl) return null;
  return { webhookUrl };
}

// Slack section text has a 3000-char limit; keep well under it.
const SLACK_TEXT_LIMIT = 2800;

// Escape the characters Slack mrkdwn treats specially, so user text renders verbatim.
function esc(text: string): string {
  return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

export async function postSlackFeedback(
  cfg: SlackConfig,
  sub: FeedbackSubmission,
): Promise<IntegrationResult> {
  const meta = TYPE_META[sub.type];

  const fields = [
    `*From:* ${esc(sub.email ?? "Anonymous")}`,
    `*Source:* ${sub.source === "app" ? "App" : "Web"}`,
    sub.appVersion ? `*Version:* ${esc(sub.appVersion)}` : null,
    sub.os ? `*macOS:* ${esc(sub.os)}` : null,
    `*Type:* ${meta.emoji} ${meta.label}`,
    sub.sentiment ? `*Sentiment:* ${SENTIMENT_EMOJI[sub.sentiment]}` : null,
  ]
    .filter(Boolean)
    .join("\n");

  const payload = {
    // Per-message identity override. Slack honours these only for classic
    // incoming webhooks; app-managed webhooks ignore them and fall back to the
    // app's configured name/icon (set those in the Slack app settings instead).
    username: "Olma Feedback",
    icon_url: "https://olma.app/apple-touch-icon.png",
    text: `We just got some feedback on Olma: ${meta.label}`,
    blocks: [
      {
        type: "section",
        text: { type: "mrkdwn", text: "*We just got some feedback on Olma!*" },
      },
      {
        type: "section",
        text: { type: "mrkdwn", text: fields },
      },
      {
        type: "section",
        text: { type: "mrkdwn", text: `*Feedback:*\n${esc(sub.message.slice(0, SLACK_TEXT_LIMIT))}` },
      },
    ],
  };

  try {
    const res = await fetch(cfg.webhookUrl, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    });
    const body = await res.text();
    return { ok: res.ok, status: res.status, body };
  } catch (err) {
    return { ok: false, status: 0, body: err instanceof Error ? err.message : String(err) };
  }
}
