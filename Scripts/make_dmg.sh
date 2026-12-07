#!/bin/zsh

# Builds a styled drag-to-Applications DMG from an already-signed (ideally
# notarised + stapled) Olma.app, then notarises + staples the DMG itself so it
# verifies offline on a tester's Mac.
#
# Usage:  Scripts/make_dmg.sh <path-to-Olma.app> [output-dir]
#   e.g.  Scripts/make_dmg.sh /Applications/Olma.app build/dist
#
# Notarisation of the DMG runs when the OLMA_NOTARY_* triple is set (same creds
# bundle.sh reads) and OLMA_SKIP_NOTARIZE != 1. The app you pass in should
# already be notarised + stapled (bundle.sh does that) — this is the second
# notarisation round, for the DMG wrapper.
#
# Prereqs: Node.js (npx, for appdmg) and the Sparkle/notary creds in the env.

set -e

APP_PATH="${1:-}"
OUT_DIR="${2:-./build/dist}"
APP_NAME="Olma"
SCRIPT_DIR="${0:A:h}"

if [[ -z "$APP_PATH" || ! -d "$APP_PATH" ]]; then
    echo "Usage: $0 <path-to-Olma.app> [output-dir]" >&2
    exit 1
fi

# Absolute path: `defaults read` (used for VERSION below) rejects relative paths,
# so a caller passing ./build/... would otherwise silently fall back to 0.0.0.
APP_PATH="$(cd "$APP_PATH" && pwd)"

command -v npx >/dev/null 2>&1 || {
    echo "npx (Node.js) not found — needed to run appdmg for the styled DMG." >&2
    exit 1
}

VERSION=$(defaults read "$APP_PATH/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo "0.0.0")
mkdir -p "$OUT_DIR"

# Stage the app + assets in a temp dir so appdmg's config-relative paths resolve
# and we never mutate the source app.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP_PATH" "$STAGE/${APP_NAME}.app"

# Render the install-window background at 1x and 2x; appdmg picks the @2x
# sibling on Retina (which create-dmg can't), so the art stays sharp.
swift "$SCRIPT_DIR/make_dmg_background.swift" 1 "$STAGE/dmg-background.png"
swift "$SCRIPT_DIR/make_dmg_background.swift" 2 "$STAGE/dmg-background@2x.png"

cat > "$STAGE/appdmg.json" <<JSON
{
  "title": "${APP_NAME}",
  "icon-size": 112,
  "background": "dmg-background.png",
  "window": { "size": { "width": 640, "height": 400 } },
  "contents": [
    { "x": 160, "y": 200, "type": "file", "path": "${APP_NAME}.app" },
    { "x": 480, "y": 200, "type": "link", "path": "/Applications" }
  ]
}
JSON

DIST_DMG="${OUT_DIR}/${APP_NAME}-${VERSION}.dmg"
rm -f "$DIST_DMG"
echo "==> Building DMG with appdmg..."
npx --yes appdmg "$STAGE/appdmg.json" "$DIST_DMG"

# Notarise + staple the DMG so Gatekeeper clears it offline on first open.
if [[ "${OLMA_SKIP_NOTARIZE:-0}" != "1" \
    && -n "${OLMA_NOTARY_KEY_PATH:-}" \
    && -n "${OLMA_NOTARY_KEY_ID:-}" \
    && -n "${OLMA_NOTARY_ISSUER:-}" \
    && -f "${OLMA_NOTARY_KEY_PATH:-/dev/null}" ]]; then
    echo "==> Notarising the DMG (this can take several minutes)..."
    xcrun notarytool submit "$DIST_DMG" \
        --key "$OLMA_NOTARY_KEY_PATH" \
        --key-id "$OLMA_NOTARY_KEY_ID" \
        --issuer "$OLMA_NOTARY_ISSUER" \
        --wait
    echo "==> Stapling the DMG..."
    xcrun stapler staple "$DIST_DMG"
    xcrun stapler validate "$DIST_DMG"

    # Final Gatekeeper check on the app as mounted from the DMG. Use an explicit
    # mountpoint so a stale /Volumes/Olma can't make hdiutil mount at "Olma 1"
    # (which broke the previous $NF parse of the default mountpoint).
    MNT="$STAGE/mnt"
    mkdir -p "$MNT"
    if hdiutil attach "$DIST_DMG" -nobrowse -readonly -mountpoint "$MNT" >/dev/null 2>&1; then
        spctl --assess --type execute --verbose "$MNT/${APP_NAME}.app" || {
            echo "Gatekeeper assessment failed for the app inside the DMG." >&2
            hdiutil detach "$MNT" >/dev/null 2>&1 || true
            exit 1
        }
        hdiutil detach "$MNT" >/dev/null 2>&1 || true
    fi
else
    echo "==> Skipping DMG notarisation (no creds or OLMA_SKIP_NOTARIZE=1)."
    echo "    The DMG is signed by the app inside but will warn on other Macs until notarised."
fi

echo "==> Distributable DMG: $DIST_DMG"
