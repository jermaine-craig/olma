#!/bin/zsh

# Builds Olma in Release configuration, code-signs with Developer ID (or ad-hoc
# fallback), optionally notarises, then installs to /Applications.
#
# Environment variables (all optional, but signing + notary go together for a
# distributable build):
#   OLMA_SIGN_IDENTITY      Full codesign identity. Defaults to
#                           "Developer ID Application: Other Shapes Ltd (59JLYGV29U)"
#                           if installed; otherwise falls back to ad-hoc "-".
#   OLMA_NOTARY_KEY_PATH    Path to App Store Connect API .p8.
#   OLMA_NOTARY_KEY_ID      10-char Key ID.
#   OLMA_NOTARY_ISSUER      Issuer UUID.
#   OLMA_SKIP_NOTARIZE      Set to 1 to skip notarisation even when creds present
#                           (useful for fast local-test bundles).

set -e

APP_NAME="Olma"
BUNDLE_ID="com.othershapes.olma"
RELEASE_DIR="./build/Build/Products/Release"
APP_PATH="${RELEASE_DIR}/${APP_NAME}.app"
INSTALL_PATH="/Applications/${APP_NAME}.app"
DEFAULT_IDENTITY="Developer ID Application: Other Shapes Ltd (59JLYGV29U)"

# --- Resolve signing identity ---------------------------------------------
SIGN_IDENTITY="${OLMA_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -q "$DEFAULT_IDENTITY"; then
        SIGN_IDENTITY="$DEFAULT_IDENTITY"
    fi
fi

if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="-"
    echo "==> WARNING: no Developer ID found, falling back to ad-hoc signing."
    echo "    The resulting bundle will trip Gatekeeper on any other Mac."
fi

# --- Decide whether to notarise ------------------------------------------
NOTARIZE=false
if [[ "$SIGN_IDENTITY" != "-" ]] \
    && [[ "${OLMA_SKIP_NOTARIZE:-0}" != "1" ]] \
    && [[ -n "${OLMA_NOTARY_KEY_PATH:-}" ]] \
    && [[ -n "${OLMA_NOTARY_KEY_ID:-}" ]] \
    && [[ -n "${OLMA_NOTARY_ISSUER:-}" ]] \
    && [[ -f "${OLMA_NOTARY_KEY_PATH:-/dev/null}" ]]; then
    NOTARIZE=true
fi

echo "==> Signing identity:   $SIGN_IDENTITY"
echo "==> Notarisation:       $($NOTARIZE && echo enabled || echo skipped)"

# --- Build autocorrect-swift Rust crate ----------------------------------
echo "==> Building autocorrect-swift..."
mkdir -p build
cargo build -p autocorrect-swift --release \
    --target aarch64-apple-darwin \
    --manifest-path=asian-autocorrect/Cargo.toml
cp ./asian-autocorrect/target/aarch64-apple-darwin/release/libautocorrect_swift.dylib \
    ./build/libautocorrect_swift.dylib
install_name_tool -id "@rpath/libautocorrect_swift.dylib" ./build/libautocorrect_swift.dylib

# Sign the loose dylib so xcodebuild's embed step sees a valid signature.
# A later --deep pass on the .app re-signs everything with the same identity.
DYLIB_SIGN_FLAGS=(--force --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    DYLIB_SIGN_FLAGS+=(--options runtime --timestamp)
fi
codesign "${DYLIB_SIGN_FLAGS[@]}" ./build/libautocorrect_swift.dylib

# --- Xcode Release build (unsigned; we sign manually after) --------------
echo "==> Building ${APP_NAME} (Release)..."
BUILD_OUTPUT=$(xcodebuild \
    -scheme "${APP_NAME}" \
    -configuration Release \
    -jobs 8 \
    -derivedDataPath build \
    -quiet \
    -destination 'platform=macOS,arch=arm64' \
    -skipPackagePluginValidation \
    -skipMacroValidation \
    -clonedSourcePackagesDirPath SourcePackages \
    -skipUnavailableActions \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGNING_REQUIRED=NO \
    build 2>&1)

if command -v xcpretty &> /dev/null; then
    echo "$BUILD_OUTPUT" | xcpretty --simple --color
fi

if [[ "$BUILD_OUTPUT" =~ "BUILD FAILED" ]]; then
    echo "$BUILD_OUTPUT" | tail -40
    echo "Build failed!"
    exit 1
fi

if [[ ! -d "$APP_PATH" ]]; then
    echo "Expected app at ${APP_PATH} but it isn't there."
    exit 1
fi

# --- Code sign the bundle -------------------------------------------------
echo "==> Code signing the bundle..."
APP_SIGN_FLAGS=(--force --deep --sign "$SIGN_IDENTITY" \
    --identifier "$BUNDLE_ID" \
    --entitlements "Olma/Olma.entitlements" \
    --options runtime)
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    APP_SIGN_FLAGS+=(--timestamp)
fi
codesign "${APP_SIGN_FLAGS[@]}" "$APP_PATH"

xattr -dr com.apple.quarantine "$APP_PATH" 2>/dev/null || true

echo "==> Verifying signature..."
codesign --verify --deep --strict --verbose=2 "$APP_PATH" || {
    echo "Signature verification failed."
    exit 1
}

# --- Notarise + staple ---------------------------------------------------
if $NOTARIZE; then
    ZIP_PATH="${RELEASE_DIR}/${APP_NAME}-for-notary.zip"
    echo "==> Zipping for notary submission..."
    rm -f "$ZIP_PATH"
    ditto -c -k --keepParent "$APP_PATH" "$ZIP_PATH"

    echo "==> Submitting to Apple notary service (this can take several minutes)..."
    if ! xcrun notarytool submit "$ZIP_PATH" \
        --key "$OLMA_NOTARY_KEY_PATH" \
        --key-id "$OLMA_NOTARY_KEY_ID" \
        --issuer "$OLMA_NOTARY_ISSUER" \
        --wait; then
        echo "Notarisation failed. Run 'xcrun notarytool log <submission-id> --key ...' to inspect."
        echo "Tip: 'xcrun notarytool history --key ... --key-id ... --issuer ...' lists submission IDs."
        exit 1
    fi

    echo "==> Stapling the notarisation ticket..."
    xcrun stapler staple "$APP_PATH"

    echo "==> Verifying staple + Gatekeeper assessment..."
    xcrun stapler validate "$APP_PATH"
    spctl --assess --type execute --verbose "$APP_PATH" || {
        echo "Gatekeeper assessment failed after staple."
        exit 1
    }

    rm -f "$ZIP_PATH"

    # Build a styled drag-to-Applications DMG from the stapled app, then
    # notarise + staple the DMG itself (round 2 of 2). Output: build/dist/Olma-X.Y.Z.dmg.
    echo "==> Building drag-to-Applications DMG..."
    ./Scripts/make_dmg.sh "$APP_PATH" "./build/dist"
fi

# --- Install --------------------------------------------------------------
echo "==> Installing to ${INSTALL_PATH}..."
pkill -f "${APP_NAME}.app/Contents/MacOS/${APP_NAME}" 2>/dev/null || true
sleep 0.5

if [[ -d "$INSTALL_PATH" ]]; then
    rm -rf "$INSTALL_PATH"
fi
ditto "$APP_PATH" "$INSTALL_PATH"
xattr -dr com.apple.quarantine "$INSTALL_PATH" 2>/dev/null || true

/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -f "$INSTALL_PATH" 2>/dev/null || true

echo ""
if $NOTARIZE; then
    echo "✓ Signed (Developer ID) + notarised + stapled, installed to ${INSTALL_PATH}"
elif [[ "$SIGN_IDENTITY" != "-" ]]; then
    echo "✓ Signed (Developer ID, not notarised), installed to ${INSTALL_PATH}"
else
    echo "✓ Ad-hoc signed (dev only, not distributable), installed to ${INSTALL_PATH}"
fi
echo ""
echo "Launch with:  open '${INSTALL_PATH}'"
echo "(or hit ⌘Space and type Olma)"
