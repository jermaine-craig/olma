// Loops contact upsert for the waitlist form.
// Docs: https://loops.so/docs/api-reference/update-contact
//
// We use the *update* endpoint, which creates the contact if the email is new.
// That gives us idempotent waitlist behaviour: a repeat signup succeeds instead
// of erroring with a 409 (which create-contact would return).

const LOOPS_UPDATE_ENDPOINT = "https://app.loops.so/api/v1/contacts/update";

export interface LoopsConfig {
  apiKey: string;
  mailingListId?: string;
}

export function readLoopsConfig(): LoopsConfig | null {
  const apiKey = process.env.LOOPS_API_KEY?.trim();
  if (!apiKey) return null;
  const mailingListId = process.env.LOOPS_MAILING_LIST_ID?.trim() || undefined;
  return { apiKey, mailingListId };
}

export interface LoopsResult {
  ok: boolean;
  status: number;
  body: string;
}

export async function upsertLoopsContact(
  cfg: LoopsConfig,
  contact: { firstName: string; email: string; source?: string },
): Promise<LoopsResult> {
  const payload: Record<string, unknown> = {
    email: contact.email,
    firstName: contact.firstName,
    source: contact.source ?? "Beta",
    subscribed: true,
  };
  if (cfg.mailingListId) {
    payload.mailingLists = { [cfg.mailingListId]: true };
  }

  try {
    const res = await fetch(LOOPS_UPDATE_ENDPOINT, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${cfg.apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(payload),
    });
    const body = await res.text();
    return { ok: res.ok, status: res.status, body };
  } catch (err) {
    return { ok: false, status: 0, body: err instanceof Error ? err.message : String(err) };
  }
}
