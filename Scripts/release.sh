#!/bin/zsh

# Olma release command — one shot from version bump to a published update.
#
# What it does, in order:
#   1. Sets MARKETING_VERSION to the version you pass and AUTO-increments the
#      integer build number (CFBundleVersion / sparkle:version). You never touch
#      the build number by hand — it's derived as (highest in appcast) + 1, kept
#      monotonic so Sparkle keeps offering updates to existing users. The human
#      version is the marketing version everywhere user-facing.
#   2. Builds + Developer-ID signs + notarises + staples the app and a DMG
#      (delegates to bundle.sh — needs the OLMA_NOTARY_* creds + the Sparkle
#      EdDSA key in the login keychain).
#   3. Copies the DMG into site/public/releases/ and signs it for Sparkle.
#   4. Prepends a new <item> to site/public/appcast.xml (the Sparkle feed).
#   5. Prepends an entry to site/content/changelog.json (the /changelog page).
#   6. Deploys the site to Vercel so the feed + changelog go live.
#   7. Commits the version bump + appcast + changelog and pushes.
#
# Usage:
#   ./Scripts/release.sh <version> --notes <file> [options]
#   ./Scripts/release.sh 1.1.0 --notes _temp/notes-1.1.0.md
#
#   Notes file: the first non-bullet, non-empty line is the one-line summary;
#   every line starting with "- " is a bullet (shown in the appcast + changelog).
#
#   These notes go straight to users (in-app updater + /changelog), many of them
#   non-technical or not native English speakers. Write in plain, simple English
#   — see Scripts/release-notes.template.md for the style guide and examples.
#
# Options:
#   --notes <file>    Release-notes file (required unless --summary + stdin used).
#   --summary <text>  One-line summary (overrides the notes file's first line).
#   --min-os <ver>    minimumSystemVersion for the appcast item (default 14.0).
#   --no-deploy       Skip the Vercel deploy.
#   --no-push         Skip the git commit + push.
#   --skip-build      Reuse an existing build/dist DMG (re-run after a failure).
#   --dry-run         Generate the appcast item + changelog entry into _temp/
#                     for review. No version write, build, deploy, push, or
#                     changes to tracked files.

set -e
setopt no_nomatch 2>/dev/null || true

ROOT_DIR="${0:A:h}/.."
cd "$ROOT_DIR"
ROOT_DIR="$(pwd)"

err() { print -r -- "release: $1" >&2; exit 1; }
step() { print -r -- ""; print -r -- "==> $1"; }

# ── Parse args ──────────────────────────────────────────────────────────────
VERSION=""
NOTES_FILE=""
SUMMARY=""
MIN_OS="14.0"
DO_DEPLOY=1; DO_PUSH=1; DO_BUILD=1; DRY_RUN=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --notes)    NOTES_FILE="${2:-}"; shift 2;;
        --summary)  SUMMARY="${2:-}"; shift 2;;
        --min-os)   MIN_OS="${2:-}"; shift 2;;
        --no-deploy) DO_DEPLOY=0; shift;;
        --no-push)  DO_PUSH=0; shift;;
        --skip-build) DO_BUILD=0; shift;;
        --dry-run)  DRY_RUN=1; shift;;
        -h|--help)  sed -n '3,40p' "$0"; exit 0;;
        -*)         err "unknown option: $1";;
        *)          [[ -z "$VERSION" ]] && VERSION="$1" || err "unexpected arg: $1"; shift;;
    esac
done

[[ -n "$VERSION" ]] || err "missing <version> (e.g. 1.1.0). See --help."
[[ "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || err "version must be X.Y.Z, got: $VERSION"

PBXPROJ="Olma.xcodeproj/project.pbxproj"
INFO_PLIST="Olma/Olma-Info.plist"
APPCAST="site/public/appcast.xml"
CHANGELOG="site/content/changelog.json"
RELEASES_DIR="site/public/releases"
RELEASE_META="site/lib/release.ts"

# ── Read + parse notes ──────────────────────────────────────────────────────
NOTES_CONTENT=""
if [[ -n "$NOTES_FILE" ]]; then
    [[ -f "$NOTES_FILE" ]] || err "notes file not found: $NOTES_FILE"
    NOTES_CONTENT="$(cat "$NOTES_FILE")"
fi

ITEMS="$(print -r -- "$NOTES_CONTENT" | grep -E '^[[:space:]]*-[[:space:]]+' | sed -E 's/^[[:space:]]*-[[:space:]]+//' || true)"
[[ -n "$ITEMS" ]] || err "no '- ' bullet lines found in notes — give at least one."

if [[ -z "$SUMMARY" ]]; then
    SUMMARY="$(print -r -- "$NOTES_CONTENT" | grep -vE '^[[:space:]]*-[[:space:]]+' | grep -vE '^[[:space:]]*$' | head -1 || true)"
fi
[[ -n "$SUMMARY" ]] || err "no summary line found in notes (and --summary not given)."

# ── Compute the next build number from the appcast ──────────────────────────
[[ -f "$APPCAST" ]] || err "appcast not found at $APPCAST"
CURRENT_MAX="$(grep -oE '<sparkle:version>[0-9]+' "$APPCAST" | grep -oE '[0-9]+' | sort -n | tail -1)"
[[ -n "$CURRENT_MAX" ]] || CURRENT_MAX=0
BUILD=$((CURRENT_MAX + 1))

PUBDATE="$(date -u +'%a, %d %b %Y %H:%M:%S +0000')"
HUMAN_DATE="$(date -u +'%d %b %Y' | sed 's/^0//')"
ENCLOSURE_URL="https://olma.app/releases/Olma-${VERSION}.dmg"

print -r -- "──────────────────────────────────────────────"
print -r -- "  Olma release ${VERSION}  (build ${BUILD}, min macOS ${MIN_OS})"
print -r -- "  Summary: ${SUMMARY}"
print -r -- "  Bullets:"
print -r -- "$ITEMS" | sed 's/^/    • /'
if (( DRY_RUN )); then print -r -- "  MODE: dry-run (no build / deploy / push)"; fi
print -r -- "──────────────────────────────────────────────"

# Helper: stage the appcast item + changelog entry. Args switch real vs temp.
write_feed_and_changelog() {
    local appcast_path="$1" changelog_path="$2" edsig="$3" length="$4"
    local items_file; items_file="$(mktemp)"
    print -r -- "$ITEMS" > "$items_file"
    python3 - "$appcast_path" "$changelog_path" "$VERSION" "$BUILD" "$PUBDATE" \
        "$HUMAN_DATE" "$MIN_OS" "$ENCLOSURE_URL" "$edsig" "$length" "$SUMMARY" \
        "$items_file" <<'PY'
import html, json, sys
import xml.dom.minidom
(appcast, changelog, version, build, pubdate, human_date, min_os,
 url, edsig, length, summary, items_file) = sys.argv[1:13]
items = [l.rstrip("\n") for l in open(items_file, encoding="utf-8") if l.strip()]

# Escape each bullet: the description is HTML rendered in a WebView and lives
# inside a CDATA block. Escaping fixes broken rendering for &/< AND makes a
# literal ]]> impossible (its > becomes &gt;), so the CDATA can't close early.
li = "\n".join(f"                    <li>{html.escape(it)}</li>" for it in items)
item = (
    "        <item>\n"
    f"            <title>Version {version}</title>\n"
    f"            <pubDate>{pubdate}</pubDate>\n"
    f"            <sparkle:version>{build}</sparkle:version>\n"
    f"            <sparkle:shortVersionString>{version}</sparkle:shortVersionString>\n"
    f"            <sparkle:minimumSystemVersion>{min_os}</sparkle:minimumSystemVersion>\n"
    "            <description><![CDATA[\n"
    f"                <h3>Olma {version}</h3>\n"
    "                <ul>\n"
    f"{li}\n"
    "                </ul>\n"
    "            ]]></description>\n"
    f'            <enclosure url="{url}"\n'
    f'                       sparkle:edSignature="{edsig}"\n'
    f'                       length="{length}"\n'
    '                       type="application/x-apple-diskimage"/>\n'
    "        </item>"
)
src = open(appcast, encoding="utf-8").read()
marker = "<language>en</language>"
if marker not in src:
    sys.exit("appcast: <language>en</language> marker not found")
i = src.index(marker) + len(marker)
open(appcast, "w", encoding="utf-8").write(src[:i] + "\n\n" + item + src[i:])

# Fail loudly if the edit produced malformed XML — a broken feed means Sparkle
# can't parse it and no user gets any update until it's hand-fixed.
try:
    xml.dom.minidom.parse(appcast)
except Exception as e:
    sys.exit(f"appcast XML is malformed after update: {e}")

data = json.load(open(changelog, encoding="utf-8"))
data = [e for e in data if e.get("version") != version]
data.insert(0, {"version": version, "date": human_date,
                "summary": summary, "items": items})
with open(changelog, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
    f.write("\n")
PY
    rm -f "$items_file"
}

# ── Dry run: generate into _temp and stop ───────────────────────────────────
if (( DRY_RUN )); then
    mkdir -p _temp
    cp "$APPCAST" _temp/appcast.preview.xml
    cp "$CHANGELOG" _temp/changelog.preview.json
    write_feed_and_changelog _temp/appcast.preview.xml _temp/changelog.preview.json \
        "DRYRUN_edSignature_PLACEHOLDER" "0"
    step "Dry run complete. Review:"
    print -r -- "  _temp/appcast.preview.xml   (new <item> at top of <channel>)"
    print -r -- "  _temp/changelog.preview.json (new entry at index 0)"
    exit 0
fi

# ── Preflight for a real release ────────────────────────────────────────────
command -v python3 >/dev/null || err "python3 not found"
command -v jq >/dev/null || err "jq not found"
[[ -n "${OLMA_NOTARY_KEY_PATH:-}" && -f "${OLMA_NOTARY_KEY_PATH:-/dev/null}" ]] \
    || err "OLMA_NOTARY_KEY_PATH not set / file missing — can't notarise. (Set the OLMA_NOTARY_* triple, or this won't be distributable.)"

# ── 1. Version bump ─────────────────────────────────────────────────────────
step "Setting MARKETING_VERSION=${VERSION}, CURRENT_PROJECT_VERSION=${BUILD}"
sed -i '' -E "s/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = ${VERSION};/g" "$PBXPROJ"
sed -i '' -E "s/CURRENT_PROJECT_VERSION = [0-9]+;/CURRENT_PROJECT_VERSION = ${BUILD};/g" "$PBXPROJ"

# ── 2. Build + sign + notarise + DMG ────────────────────────────────────────
DMG_SRC="build/dist/Olma-${VERSION}.dmg"
if (( DO_BUILD )); then
    step "Building + signing + notarising (bundle.sh) — this takes several minutes"
    ./bundle.sh
else
    step "Skipping build (--skip-build); expecting $DMG_SRC"
fi
[[ -f "$DMG_SRC" ]] || err "expected DMG at $DMG_SRC but it isn't there (did bundle.sh notarise? notary creds set?)"

# ── 3. Stage the DMG + sign for Sparkle ─────────────────────────────────────
step "Copying DMG into ${RELEASES_DIR} and signing for Sparkle"
mkdir -p "$RELEASES_DIR"
DEST_DMG="${RELEASES_DIR}/Olma-${VERSION}.dmg"
cp "$DMG_SRC" "$DEST_DMG"

# Stable "latest" alias for the direct beta download (site/app/beta/page.tsx).
# The appcast keeps using the versioned URL for Sparkle; this is only the
# initial-download link, so it never goes stale. *.dmg is gitignored and deployed
# from the local tree by `vercel --prod`, so no git add is needed for it.
cp "$DMG_SRC" "${RELEASES_DIR}/Olma-latest.dmg"

SIGN_OUT="$(./Scripts/sign_release.sh "$DEST_DMG")"
EDSIG="$(print -r -- "$SIGN_OUT" | grep -oE 'sparkle:edSignature="[^"]*"' | sed -E 's/^sparkle:edSignature="//; s/"$//')"
LENGTH="$(print -r -- "$SIGN_OUT" | grep -oE 'length="[0-9]+"' | grep -oE '[0-9]+')"
[[ -n "$EDSIG" && -n "$LENGTH" ]] || err "could not parse signature/length from sign_release.sh: $SIGN_OUT"

# ── 4 + 5. Appcast + changelog ──────────────────────────────────────────────
step "Prepending appcast <item> and changelog entry"
write_feed_and_changelog "$APPCAST" "$CHANGELOG" "$EDSIG" "$LENGTH"
jq empty "$CHANGELOG" || err "changelog.json is not valid JSON after update"

# Keep the site's displayed version in sync (single source of truth in
# site/lib/release.ts, imported by the beta page + the homepage download CTA).
# The download link itself is the stable Olma-latest.dmg alias (copied above),
# so it never needs editing.
step "Updating site release version → ${VERSION}"
sed -i '' -E "s|^export const VERSION = \".*\";|export const VERSION = \"${VERSION}\";|" "$RELEASE_META"

# ── 6. Deploy ───────────────────────────────────────────────────────────────
if (( DO_DEPLOY )); then
    step "Deploying site to Vercel (production)"
    ( cd site && vercel deploy --prod --yes )
else
    step "Skipping deploy (--no-deploy)"
fi

# ── 7. Commit + push ────────────────────────────────────────────────────────
if (( DO_PUSH )); then
    step "Committing + pushing the release"
    git add "$PBXPROJ" "$INFO_PLIST" "$APPCAST" "$CHANGELOG" "$RELEASE_META"
    git commit -m "release ${VERSION}"
    git push
else
    step "Skipping commit + push (--no-push)"
fi

step "Done — Olma ${VERSION} (build ${BUILD}) released."
print -r -- "  Feed:      https://olma.app/appcast.xml"
print -r -- "  Changelog: https://olma.app/changelog"
print -r -- "  Download:  ${ENCLOSURE_URL}"
