// Single source of truth for the marketing site's release metadata, imported by
// both the homepage download CTA (components/beta-cta.tsx) and the /beta page.
// `release.sh` bumps VERSION here on every release (see the sed in that script).
// DOWNLOAD_URL is the stable Olma-latest.dmg alias that release.sh overwrites
// with each new build, so the link itself never needs editing.
export const VERSION = "1.3.13";
export const DOWNLOAD_URL = "/releases/Olma-latest.dmg";
