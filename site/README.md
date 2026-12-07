# olma-site

Marketing site for [Olma](https://olma.app), a fast, private dictation app for Mac.

## Stack

- Next.js 16 (App Router, React 19, TypeScript)
- Tailwind CSS v4
- Inter (body) + Maitree (headlines) via `next/font/google`
- Vercel for deploy

## What's here

- `/` waitlist landing (logo, headline, first name + email form)
- `POST /api/waitlist` writes the signup to Notion, sends a welcome email via Resend, posts a Slack notification
- Robots, sitemap, favicons, Open Graph metadata wired in
- Spam defences: honeypot field (`_company`), minimum submit time (2s), per-IP rate limit (3/60s)

## Local dev

```sh
cp .env.example .env.local
# fill in the four values from the matching Vercel project (or generate fresh)
npm install
npm run dev   # http://localhost:3000
```

## Env vars

| Var | Source | Required? |
|---|---|---|
| `NOTION_TOKEN` | Notion integration secret | yes (write blocks without it) |
| `NOTION_WAITLIST_DB_ID` | Notion DB id (the "Olma: Waitlist" DB) | yes |
| `RESEND_API_KEY` | Resend dashboard | optional (welcome email skipped without) |
| `SLACK_WAITLIST_WEBHOOK_URL` | Slack incoming webhook | optional (Slack ping skipped without) |
| `OLMA_WAITLIST_FROM` | Resend From override | optional |
| `OLMA_WAITLIST_REPLY_TO` | Resend reply-to override | optional |

## Deploy

```sh
vercel deploy --prod
```

DNS: point `olma.app` (apex) and `www.olma.app` at the `olma-site` Vercel project.

## Notion schema

The waitlist database needs two properties:
- `Name` (title)
- `Email` (email type)

The signup writes firstName to `Name` and email to `Email`. No page body content; spam metadata stays in logs only.
