#!/bin/zsh

JUST_BUILD=false
if [[ "$1" == "build" ]]; then
    JUST_BUILD=true
fi

echo "Building autocorrect-swift..."
mkdir -p build
cargo build -p autocorrect-swift --release --target aarch64-apple-darwin --manifest-path=asian-autocorrect/Cargo.toml
cp ./asian-autocorrect/target/aarch64-apple-darwin/release/libautocorrect_swift.dylib ./build/libautocorrect_swift.dylib
install_name_tool -id "@rpath/libautocorrect_swift.dylib" ./build/libautocorrect_swift.dylib
codesign --force --sign - ./build/libautocorrect_swift.dylib
if [[ $? -ne 0 ]]; then
    echo "Cargo build failed!"
    exit 1
fi

# Build the app
APP_NAME="Olma"
APP_PATH="./build/Build/Products/Debug/${APP_NAME}.app"
APP_EXECUTABLE="${APP_PATH}/Contents/MacOS/${APP_NAME}"
STAGED_APP_ROOT="${TMPDIR:-/tmp}/OlmaDebugApp"
STAGED_APP_PATH="${STAGED_APP_ROOT}/${APP_NAME}.app"
STAGED_APP_EXECUTABLE="${STAGED_APP_PATH}/Contents/MacOS/${APP_NAME}"

echo "Building Olma..."
BUILD_OUTPUT=$(xcodebuild -scheme Olma -configuration Debug -jobs 8 -derivedDataPath build -quiet -destination 'platform=macOS,arch=arm64' -skipPackagePluginValidation -skipMacroValidation -UseModernBuildSystem=YES -clonedSourcePackagesDirPath SourcePackages -skipUnavailableActions CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO OTHER_CODE_SIGN_FLAGS="--entitlements Olma/Olma.entitlements" build 2>&1)

# sudo gem install xcpretty
if command -v xcpretty &> /dev/null
then
    echo "$BUILD_OUTPUT" | xcpretty --simple --color
else
    echo "$BUILD_OUTPUT"
fi

# Check if build output contains BUILD FAILED or if the command failed
if [[ $? -eq 0 ]] && [[ ! "$BUILD_OUTPUT" =~ "BUILD FAILED" ]]; then
    # Sign with a stable self-signed identity so the macOS Accessibility grant
    # survives across rebuilds (ad-hoc churns the cdhash every build, which
    # silently invalidates the TCC entry). Prefer an Olma-named cert; fall back
    # to the legacy "Gist Stable Code Signing" cert left over from the rename;
    # finally fall back to ad-hoc.
    SIGNING_IDENTITY="Olma Stable Code Signing"
    if ! security find-certificate -c "$SIGNING_IDENTITY" >/dev/null 2>&1; then
        SIGNING_IDENTITY="Gist Stable Code Signing"
    fi
    if security find-certificate -c "$SIGNING_IDENTITY" >/dev/null 2>&1; then
        echo "Signing with stable identity: $SIGNING_IDENTITY"
        codesign --force --deep --sign "$SIGNING_IDENTITY" --identifier com.othershapes.olma --entitlements Olma/Olma.entitlements "$APP_PATH"
    else
        echo "No stable signing cert found; falling back to ad-hoc (Accessibility grant will not persist across rebuilds)"
        codesign --force --deep --sign - --identifier com.othershapes.olma --entitlements Olma/Olma.entitlements "$APP_PATH"
    fi
    if [[ $? -ne 0 ]]; then
        echo "Code signing failed!"
        exit 1
    fi

    echo "Building successful!"
    if $JUST_BUILD; then
        exit 0
    fi
    echo "Starting the app..."
    # Launch from a non-protected temp location so local QA does not trigger
    # macOS Documents-folder privacy prompts just because the repo lives there.
    rm -rf "$STAGED_APP_ROOT"
    mkdir -p "$STAGED_APP_ROOT"
    ditto "$APP_PATH" "$STAGED_APP_PATH"
    # Remove quarantine attribute if exists
    xattr -d com.apple.quarantine "$STAGED_APP_PATH" 2>/dev/null || true
    # Run the app and show logs
    "$STAGED_APP_EXECUTABLE"
else
    echo "Build failed!"
    exit 1
fi
