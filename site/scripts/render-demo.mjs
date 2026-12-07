// Render the /demo film to a clean, smooth MP4.
//
// Loads /demo?frames=1, seeks to each exact frame, screenshots it, and pipes the
// PNGs straight into ffmpeg at 30fps while muxing Hugo's voiceover — so the video
// is frame-perfect and locked to the audio (no real-time capture jitter).
//
// Usage:  node scripts/render-demo.mjs [maxSeconds]
//   maxSeconds — optional, render only the first N seconds (for a quick test).
// Requires the dev server running on :3000 and ffmpeg on PATH.

import puppeteer from "puppeteer-core";
import { spawn } from "node:child_process";

const CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const URL = "http://localhost:3000/studio?frames=1";
const AUDIO = "public/demo-audio/hugo.mp3";
const OUT = "public/demo-assets/olma-demo.mp4";
const FPS = 30;
const W = 1920;
const H = 1080;
const maxSeconds = process.argv[2] ? Number(process.argv[2]) : Infinity;

const browser = await puppeteer.launch({
  executablePath: CHROME,
  headless: "new",
  args: ["--no-sandbox", "--force-color-profile=srgb", "--hide-scrollbars"],
});
const page = await browser.newPage();
await page.setViewport({ width: W, height: H, deviceScaleFactor: 1 });
await page.goto(URL, { waitUntil: "networkidle0", timeout: 60000 });
await page.evaluate(() => document.fonts.ready);
await page.waitForFunction("typeof window.__demoSeek === 'function'", { timeout: 15000 });

const totalMs = Math.min(await page.evaluate(() => window.__demoTotal), maxSeconds * 1000);
const frameCount = Math.ceil((totalMs / 1000) * FPS);
console.log(`rendering ${frameCount} frames (${(totalMs / 1000).toFixed(1)}s @ ${FPS}fps) → ${OUT}`);

const ff = spawn("ffmpeg", [
  "-y",
  "-f", "image2pipe", "-framerate", String(FPS), "-i", "-",
  "-i", AUDIO,
  "-map", "0:v:0", "-map", "1:a:0",
  "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "20", "-preset", "medium",
  "-c:a", "aac", "-b:a", "192k",
  "-movflags", "+faststart", "-shortest",
  OUT,
]);
ff.stderr.on("data", () => {}); // swallow ffmpeg progress chatter
const ffDone = new Promise((res, rej) => {
  ff.on("close", (code) => (code === 0 ? res() : rej(new Error(`ffmpeg exited ${code}`))));
});

const nextPaint = () =>
  page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));

for (let i = 0; i < frameCount; i++) {
  const ms = Math.min(totalMs, Math.round((i * 1000) / FPS));
  await page.evaluate((m) => window.__demoSeek(m), ms);
  await nextPaint();
  const buf = await page.screenshot({ type: "png" });
  if (!ff.stdin.write(buf)) await new Promise((r) => ff.stdin.once("drain", r));
  if (i % 300 === 0) console.log(`  ${i}/${frameCount} (${((i / frameCount) * 100).toFixed(0)}%)`);
}

ff.stdin.end();
await ffDone;
await browser.close();
console.log(`done → ${OUT}`);
