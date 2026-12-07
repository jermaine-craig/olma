export type FeedbackType = "bug" | "idea" | "praise" | "other";
export type FeedbackSource = "web" | "app";
export type Sentiment = 1 | 2 | 3 | 4;

export interface FeedbackSubmission {
  type: FeedbackType;
  message: string;
  email: string | null;
  sentiment: Sentiment | null;
  source: FeedbackSource;
  appVersion: string | null;
  os: string | null;
}

export const MAX_MESSAGE_LEN = 4000;
export const NOTION_TEXT_LIMIT = 2000;

export interface IntegrationResult {
  ok: boolean;
  status: number;
  body: string;
}

// Title-cased label (Notion select + Slack) and emoji (chips + Slack header).
export const TYPE_META: Record<FeedbackType, { label: string; emoji: string }> = {
  bug: { label: "Bug", emoji: "🐞" },
  idea: { label: "Idea", emoji: "💡" },
  praise: { label: "Praise", emoji: "❤️" },
  other: { label: "Other", emoji: "💬" },
};

export const SENTIMENT_EMOJI: Record<Sentiment, string> = {
  1: "😞",
  2: "😐",
  3: "🙂",
  4: "😍",
};

const TYPES = new Set<FeedbackType>(["bug", "idea", "praise", "other"]);

export function normaliseType(input: unknown): FeedbackType {
  return typeof input === "string" && TYPES.has(input as FeedbackType)
    ? (input as FeedbackType)
    : "other";
}

export function normaliseSource(input: unknown): FeedbackSource {
  return input === "app" ? "app" : "web";
}

export function normaliseSentiment(input: unknown): Sentiment | null {
  return input === 1 || input === 2 || input === 3 || input === 4 ? (input as Sentiment) : null;
}

export function cleanMessage(input: unknown): string {
  return typeof input === "string" ? input.trim().slice(0, MAX_MESSAGE_LEN) : "";
}

// version / os / email-from-query: short, single-line, optional.
export function cleanMeta(input: unknown): string | null {
  if (typeof input !== "string") return null;
  const v = input.replace(/\s+/g, " ").trim().slice(0, 120);
  return v.length > 0 ? v : null;
}
