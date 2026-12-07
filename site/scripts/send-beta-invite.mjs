#!/usr/bin/env node
// Send a single Olma beta invite via Resend, or check domain verification.
//
//   node scripts/send-beta-invite.mjs <email> [firstName]   # send the invite
//   node scripts/send-beta-invite.mjs <email> --dry-run      # render only, don't send
//   node scripts/send-beta-invite.mjs --check-domain         # list Resend domains + olma.app status
//
// Config (env vars, or site/.env.local):
//   RESEND_API_KEY   required
//   OLMA_FROM        default "Jermaine at Olma <hi@olma.app>"  (must be a verified domain)
//   OLMA_REPLY_TO    default "hi@olma.app"
//   OLMA_SUBJECT     default "Welcome to the Olma beta"

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const __dirname = dirname(fileURLToPath(import.meta.url));
const TEMPLATE_PATH = join(__dirname, "beta-invite.html");
const ENV_PATH = join(__dirname, "..", ".env.local");

const DEFAULTS = {
  from: "Jermaine at Olma <hi@olma.app>",
  replyTo: "hi@olma.app",
  subject: "You're invited to try Olma",
};

// --- config -----------------------------------------------------------------

function loadEnvLocal() {
  // A standalone node script doesn't get Next's automatic .env.local loading,
  // so pull keys from there if they aren't already in the environment.
  try {
    const raw = readFileSync(ENV_PATH, "utf8");
    for (const line of raw.split("\n")) {
      const trimmed = line.trim();
      if (!trimmed || trimmed.startsWith("#")) continue;
      const eq = trimmed.indexOf("=");
      if (eq === -1) continue;
      const key = trimmed.slice(0, eq).trim();
      const val = trimmed.slice(eq + 1).trim().replace(/^["']|["']$/g, "");
      if (!(key in process.env)) process.env[key] = val;
    }
  } catch {
    // No .env.local is fine; rely on the real environment.
  }
}

function requireApiKey() {
  const key = process.env.RESEND_API_KEY;
  if (!key) {
    console.error(
      "Missing RESEND_API_KEY. Set it in site/.env.local or pass it inline:\n" +
        "  RESEND_API_KEY=re_... node scripts/send-beta-invite.mjs you@example.com",
    );
    process.exit(1);
  }
  return key;
}

// --- plain-text fallback (deliverability) -----------------------------------

function plainText(firstName) {
  return [
    `Hi ${firstName},`,
    "",
    "You're invited to the Olma beta.",
    "",
    "Olma is fast, private dictation for your Mac. Hold a shortcut, talk, and",
    "your words appear wherever you're typing. It all runs on-device, so nothing",
    "leaves your machine.",
    "",
    "This is an early build, so expect bugs and rough edges. That's where you",
    "come in.",
    "",
    "Download Olma for Mac: https://olma.app/beta",
    "(Apple Silicon Mac, macOS 14 or later.)",
    "",
    "Hit a bug, have an idea, or just want to tell us what you think? It all",
    "helps: https://olma.app/feedback",
    "",
    "There's a Share feedback link inside the app too.",
    "",
    "The beta includes 100 free minutes to get you started. Run out? Reply here",
    "and we'll top you up.",
    "",
    "Thanks for helping shape this.",
    "Jermaine",
    "",
    "Olma by Other Shapes. Reply to this email or write to hi@olma.app.",
  ].join("\n");
}

function renderHtml(firstName) {
  return readFileSync(TEMPLATE_PATH, "utf8").replaceAll("{{FIRST_NAME}}", firstName);
}

// --- Resend calls -----------------------------------------------------------

async function checkDomain(apiKey) {
  const res = await fetch("https://api.resend.com/domains", {
    headers: { Authorization: `Bearer ${apiKey}` },
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    console.error(`Resend domains lookup failed (${res.status}):`, JSON.stringify(data));
    process.exit(1);
  }
  const domains = data.data ?? data ?? [];
  if (!Array.isArray(domains) || domains.length === 0) {
    console.log("No domains found in this Resend account. Add olma.app at https://resend.com/domains");
    return;
  }
  console.log("Resend domains:");
  for (const d of domains) {
    console.log(`  - ${d.name}: ${d.status}  (region ${d.region ?? "?"}, id ${d.id})`);
  }
  const olma = domains.find((d) => d.name === "olma.app");
  if (!olma) {
    console.log("\nolma.app is NOT added to this Resend account.");
  } else if (olma.status === "verified") {
    console.log("\nolma.app is verified — you can send from it.");
  } else {
    console.log(`\nolma.app status is "${olma.status}" — not ready to send yet. Finish DNS verification in Resend.`);
  }
}

async function sendInvite(apiKey, { to, firstName, dryRun }) {
  const payload = {
    from: process.env.OLMA_FROM ?? DEFAULTS.from,
    to: [to],
    reply_to: process.env.OLMA_REPLY_TO ?? DEFAULTS.replyTo,
    subject: process.env.OLMA_SUBJECT ?? DEFAULTS.subject,
    html: renderHtml(firstName),
    text: plainText(firstName),
  };

  if (dryRun) {
    console.log("DRY RUN — not sending. Payload:");
    console.log(`  from:     ${payload.from}`);
    console.log(`  to:       ${to}`);
    console.log(`  reply_to: ${payload.reply_to}`);
    console.log(`  subject:  ${payload.subject}`);
    console.log(`  greeting: Hi ${firstName},`);
    console.log(`\nHTML preview file: ${TEMPLATE_PATH}`);
    return;
  }

  const res = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${apiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(payload),
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    console.error(`Send failed (${res.status}):`, JSON.stringify(data));
    process.exit(1);
  }
  console.log(`Sent invite to ${to}  (id ${data.id})`);
}

// --- CLI --------------------------------------------------------------------

async function main() {
  loadEnvLocal();
  const args = process.argv.slice(2);

  if (args.includes("--check-domain")) {
    await checkDomain(requireApiKey());
    return;
  }

  const dryRun = args.includes("--dry-run");
  const positional = args.filter((a) => !a.startsWith("--"));
  const to = positional[0];
  const firstName = positional[1] ?? "there";

  if (!to || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(to)) {
    console.error("Usage: node scripts/send-beta-invite.mjs <email> [firstName] [--dry-run]");
    console.error("       node scripts/send-beta-invite.mjs --check-domain");
    process.exit(1);
  }

  // A dry run only renders the payload, so it doesn't need an API key.
  const apiKey = dryRun ? "" : requireApiKey();
  await sendInvite(apiKey, { to, firstName, dryRun });
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
