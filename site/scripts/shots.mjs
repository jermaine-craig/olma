// Visual-diff screenshots for the landing site.
//
// Boots `next dev` (or reuses a server already on the port), then captures
// full-page screenshots of each route at mobile / tablet / desktop widths so
// layout bugs that typecheck/lint can't see ("crushed on mobile") get caught by
// eye before a manual `vercel --prod`.
//
//   npm run shots                 # landing page at all three widths
//   npm run shots -- /beta /      # specific routes
//
// Output: site/_temp/shots/<timestamp>-<route>-<width>.png  (gitignored)
// Requires Google Chrome (override with CHROME_PATH). Drives it via
// puppeteer-core, so there's no bundled-browser download.

import { spawn } from "node:child_process";
import { mkdir, readdir, access } from "node:fs/promises";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import puppeteer from "puppeteer-core";

// Default to Next's standard port so an existing `npm run dev` is reused — Next
// locks per project dir and refuses to start a second instance anyway.
const PORT = Number(process.env.PORT) || 3000;
const BASE = `http://localhost:${PORT}`;
const VIEWPORTS = [
  { name: "mobile", width: 375 },
  { name: "tablet", width: 768 },
  { name: "desktop", width: 1440 },
];
const CHROME_CANDIDATES = [
  process.env.CHROME_PATH,
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  "/Applications/Chromium.app/Contents/MacOS/Chromium",
  "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
].filter(Boolean);

const siteRoot = resolve(fileURLToPath(import.meta.url), "../..");
const routes = process.argv.slice(2).length ? process.argv.slice(2) : ["/"];

async function findChrome() {
  for (const p of CHROME_CANDIDATES) {
    try {
      await access(p);
      return p;
    } catch {}
  }
  throw new Error(
    "No Chrome found. Install Google Chrome or set CHROME_PATH=/path/to/chrome.",
  );
}

async function isUp() {
  try {
    const res = await fetch(BASE, { signal: AbortSignal.timeout(1500) });
    return res.ok || res.status < 500;
  } catch {
    return false;
  }
}

async function waitForServer(timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (await isUp()) return;
    await new Promise((r) => setTimeout(r, 500));
  }
  throw new Error(`Dev server never came up on ${BASE} (waited ${timeoutMs}ms).`);
}

// A timestamp folder name like 2026-06-21-1432, in local time.
function stamp() {
  const d = new Date();
  const p = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}-${p(d.getHours())}${p(d.getMinutes())}`;
}

const slug = (route) => (route === "/" ? "home" : route.replace(/^\/+/, "").replace(/\//g, "-"));

async function main() {
  const chrome = await findChrome();

  let devServer = null;
  if (await isUp()) {
    console.log(`Reusing server already on ${BASE}`);
  } else {
    console.log(`Starting next dev on :${PORT} …`);
    devServer = spawn("npx", ["next", "dev", "-p", String(PORT)], {
      cwd: siteRoot,
      stdio: ["ignore", "ignore", "inherit"],
    });
    await waitForServer(120_000);
  }

  const outDir = join(siteRoot, "_temp", "shots");
  await mkdir(outDir, { recursive: true });
  const ts = stamp();
  const saved = [];

  const browser = await puppeteer.launch({
    executablePath: chrome,
    headless: true,
    args: ["--hide-scrollbars", "--force-color-profile=srgb"],
  });

  try {
    const page = await browser.newPage();
    for (const route of routes) {
      for (const vp of VIEWPORTS) {
        await page.setViewport({ width: vp.width, height: 900, deviceScaleFactor: 2 });
        const res = await page.goto(`${BASE}${route}`, {
          waitUntil: "networkidle2",
          timeout: 60_000,
        });
        if (!res || !res.ok()) {
          console.warn(`  ! ${route} returned ${res ? res.status() : "no response"}`);
        }
        // Let fonts settle so text metrics (and the scaled app demo) are final.
        await page.evaluate(() => document.fonts.ready);
        const file = join(outDir, `${ts}-${slug(route)}-${vp.name}.png`);
        await page.screenshot({ path: file, fullPage: true });
        saved.push(file);
        console.log(`  ✓ ${route} @ ${vp.width}  →  ${file.replace(siteRoot + "/", "")}`);
      }
    }
  } finally {
    await browser.close();
    if (devServer) devServer.kill("SIGTERM");
  }

  console.log(`\n${saved.length} shot(s) in ${outDir.replace(siteRoot + "/", "")}/`);
  // Surface the newest set first when browsing the folder in Finder.
  const all = (await readdir(outDir)).filter((f) => f.startsWith(ts));
  console.log(`This run: ${all.length} file(s) tagged ${ts}`);
}

main().catch((err) => {
  console.error(err.message || err);
  process.exit(1);
});
