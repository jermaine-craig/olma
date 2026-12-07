// Regenerates the site's brand raster assets from the canonical app brand mark.
//
//   node scripts/gen-brand-assets.mjs
//
// Sources of truth:
//   - ../Olma/Assets.xcassets/OlmaBrandRing.imageset/icon.svg  (the dot-grid "O")
//   - ../Olma/Assets.xcassets/AppIcon.appiconset/*.png          (rendered app icon)
//
// Produces, in public/:
//   - olma-icon-light.png  white mark on transparent  (for dark surfaces: hero pill, legal header)
//   - olma-icon-dark.png   charcoal mark on transparent
//   - favicon-16/32/480.png, apple-touch-icon.png, favicon.ico  (app-icon style, matches macOS)

import sharp from "sharp";
import { readFile, writeFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
const SITE = resolve(here, "..");
const APP = resolve(SITE, "../Olma/Assets.xcassets");
const PUB = resolve(SITE, "public");

const MARK_SVG = resolve(APP, "OlmaBrandRing.imageset/icon.svg");
const APPICON = (name) => resolve(APP, `AppIcon.appiconset/${name}`);
const out = (name) => resolve(PUB, name);

const LIGHT = "#F7F7F7"; // matches --color-fg, for dark surfaces
const DARK = "#1C1917"; // matches the app's square mark

async function renderMark(fill, size, dest) {
  const svg = (await readFile(MARK_SVG, "utf8")).replaceAll('fill="black"', `fill="${fill}"`);
  await sharp(Buffer.from(svg)).resize(size, size).png().toFile(dest);
  console.log("✓", dest.replace(SITE + "/", ""));
}

async function fromAppIcon(src, size, dest) {
  await sharp(src).resize(size, size).png().toFile(dest);
  console.log("✓", dest.replace(SITE + "/", ""));
}

// Minimal single-image ICO container wrapping a 32×32 PNG (modern browsers read PNG-in-ICO).
async function makeIco(pngPath, dest) {
  const png = await readFile(pngPath);
  const header = Buffer.alloc(6);
  header.writeUInt16LE(0, 0); // reserved
  header.writeUInt16LE(1, 2); // type: icon
  header.writeUInt16LE(1, 4); // count
  const entry = Buffer.alloc(16);
  entry.writeUInt8(32, 0); // width
  entry.writeUInt8(32, 1); // height
  entry.writeUInt8(0, 2); // palette
  entry.writeUInt8(0, 3); // reserved
  entry.writeUInt16LE(1, 4); // colour planes
  entry.writeUInt16LE(32, 6); // bpp
  entry.writeUInt32LE(png.length, 8); // size
  entry.writeUInt32LE(6 + 16, 12); // offset
  await writeFile(dest, Buffer.concat([header, entry, png]));
  console.log("✓", dest.replace(SITE + "/", ""));
}

// Transparent marks for dark / light surfaces.
await renderMark(LIGHT, 512, out("olma-icon-light.png"));
await renderMark(DARK, 512, out("olma-icon-dark.png"));

// Favicons / touch / OG — reuse the rendered app icon so they match the Mac app exactly.
await fromAppIcon(APPICON("icon_16x16.png"), 16, out("favicon-16.png"));
await fromAppIcon(APPICON("icon_32x32.png"), 32, out("favicon-32.png"));
await fromAppIcon(APPICON("icon_512x512.png"), 480, out("favicon-480.png"));
await fromAppIcon(APPICON("icon_256x256.png"), 180, out("apple-touch-icon.png"));

// favicon.ico from a 32px app icon.
const tmp32 = out("_favicon-32-tmp.png");
await fromAppIcon(APPICON("icon_32x32.png"), 32, tmp32);
await makeIco(tmp32, out("favicon.ico"));
await import("node:fs/promises").then((m) => m.unlink(tmp32));

console.log("done");
