import { type FeedbackSubmission, type IntegrationResult, TYPE_META, SENTIMENT_EMOJI, NOTION_TEXT_LIMIT } from "./types";

const NOTION_PAGES_ENDPOINT = "https://api.notion.com/v1/pages";
const NOTION_VERSION = "2022-06-28";

export interface NotionConfig {
  apiKey: string;
  databaseId: string;
}

export function readNotionConfig(): NotionConfig | null {
  const apiKey = process.env.NOTION_API_KEY?.trim();
  const databaseId = process.env.NOTION_FEEDBACK_DB_ID?.trim();
  if (!apiKey || !databaseId) return null;
  return { apiKey, databaseId };
}

function richText(value: string) {
  return { rich_text: [{ type: "text", text: { content: value.slice(0, NOTION_TEXT_LIMIT) } }] };
}

export async function createNotionFeedbackRow(
  cfg: NotionConfig,
  sub: FeedbackSubmission,
): Promise<IntegrationResult> {
  const excerpt = sub.message.length > 60 ? `${sub.message.slice(0, 60)}…` : sub.message;

  const properties: Record<string, unknown> = {
    Name: { title: [{ type: "text", text: { content: excerpt } }] },
    Type: { select: { name: TYPE_META[sub.type].label } },
    "Full message": richText(sub.message),
    Source: { select: { name: sub.source === "app" ? "App" : "Web" } },
    Status: { select: { name: "Triage" } },
  };
  if (sub.email) properties.Email = { email: sub.email };
  if (sub.sentiment) properties.Sentiment = { select: { name: SENTIMENT_EMOJI[sub.sentiment] } };
  if (sub.appVersion) properties["App version"] = richText(sub.appVersion);
  if (sub.os) properties.macOS = richText(sub.os);

  try {
    const res = await fetch(NOTION_PAGES_ENDPOINT, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${cfg.apiKey}`,
        "Notion-Version": NOTION_VERSION,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ parent: { database_id: cfg.databaseId }, properties }),
    });
    const body = await res.text();
    return { ok: res.ok, status: res.status, body };
  } catch (err) {
    return { ok: false, status: 0, body: err instanceof Error ? err.message : String(err) };
  }
}
