// In-memory spam defences ported from the Olma proxy. The rate-limit key is now
// the trusted, Vercel-set client IP (see clientIp) rather than a client-supplied
// X-Forwarded-For, so it can't be bypassed by rotating a spoofed header. The
// limiter itself is still per-isolate; a shared store (KV/Redis) is the remaining
// follow-up if abuse spans multiple instances.

import { ipAddress } from "@vercel/functions";
import type { NextRequest } from "next/server";

export const MIN_SUBMIT_TIME_MS = 2000;
export const RATE_LIMIT_WINDOW_MS = 60_000;
export const RATE_LIMIT_MAX = 3;

const rateLimitMap = new Map<string, { count: number; resetAt: number }>();

// Opportunistic eviction of expired entries. Without it the map grows one entry
// per unique IP for the life of the isolate, a slow memory leak on the public,
// unauthenticated waitlist/feedback routes. Runs at most once per window (O(n)
// once per 60s, not per request), so it's cheap. Deleting from a Map while
// iterating its entries is safe in JS.
let lastSweepAt = 0;

function sweepExpired(now: number): void {
  if (now - lastSweepAt < RATE_LIMIT_WINDOW_MS) return;
  lastSweepAt = now;
  for (const [ip, entry] of rateLimitMap) {
    if (now > entry.resetAt) rateLimitMap.delete(ip);
  }
}

// Resolve the client IP for rate limiting. `ipAddress()` reads the IP Vercel
// stamps at the edge; Vercel overwrites X-Forwarded-For / X-Real-IP with the
// true client IP and drops client-supplied values, so this can't be spoofed.
// Falls back to "unknown" in local dev where no such header is present.
export function clientIp(req: NextRequest): string {
  return ipAddress(req) ?? "unknown";
}

export function isRateLimited(ip: string): boolean {
  const now = Date.now();
  sweepExpired(now);
  const entry = rateLimitMap.get(ip);
  if (!entry || now > entry.resetAt) {
    rateLimitMap.set(ip, { count: 1, resetAt: now + RATE_LIMIT_WINDOW_MS });
    return false;
  }
  if (entry.count >= RATE_LIMIT_MAX) return true;
  rateLimitMap.set(ip, { count: entry.count + 1, resetAt: entry.resetAt });
  return false;
}

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
export function isValidEmail(email: string): boolean {
  return email.length > 0 && email.length <= 254 && EMAIL_RE.test(email);
}

export function sanitiseFirstName(input: string): string {
  // Collapse whitespace + cap length. The cap matters because the name flows
  // into the email subject and Slack message; long strings would be ugly or
  // get clipped by the upstream.
  return input.replace(/\s+/g, " ").trim().slice(0, 80);
}
