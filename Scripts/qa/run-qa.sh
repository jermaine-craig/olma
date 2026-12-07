#!/bin/zsh
#
# Olma QA harness — end-to-end scenario suite.
#
# Drives the real product loop (scripted speech → transcription plumbing →
# post-processing → output, and optionally → a real TextEdit field) and asserts
# the exact text a user would get. Run on every feature build.
#
# Usage:
#   Scripts/qa/run-qa.sh            # run the full QA scenario suite
#   Scripts/qa/run-qa.sh <Class>    # run a single test class, e.g. OlmaQAScenarioTests
#
# The real-field paste scenario auto-skips unless this process tree has
# Accessibility permission. Everything else is deterministic and headless-safe.

set -e
cd "$(dirname "$0")/../.."

# No arg → run the whole QA harness (behaviour scenarios + visual snapshots).
# An arg → run just that test class, e.g. PillSnapshotTests.
if [[ -n "$1" ]]; then
    ONLY_TESTING_ARGS=(-only-testing:"OlmaTests/$1")
    SUITE_LABEL="OlmaTests/$1"
else
    ONLY_TESTING_ARGS=(
        -only-testing:OlmaTests/OlmaQAScenarioTests
        -only-testing:OlmaTests/OlmaQAMatrixTests
        -only-testing:OlmaTests/RelayDetectionTests
        -only-testing:OlmaTests/PillSnapshotTests
        -only-testing:OlmaTests/OnboardingSnapshotTests
    )
    SUITE_LABEL="scenarios + matrix + pill/onboarding snapshots"
fi

echo "▸ Building autocorrect-swift dylib (linked by the app target)…"
mkdir -p build
cargo build -p autocorrect-swift --release --target aarch64-apple-darwin \
    --manifest-path=asian-autocorrect/Cargo.toml
cp ./asian-autocorrect/target/aarch64-apple-darwin/release/libautocorrect_swift.dylib \
    ./build/libautocorrect_swift.dylib
install_name_tool -id "@rpath/libautocorrect_swift.dylib" ./build/libautocorrect_swift.dylib
codesign --force --sign - ./build/libautocorrect_swift.dylib

echo "▸ Running QA suite: ${SUITE_LABEL}"
# Ad-hoc sign (no Developer ID needed for local test runs) — mirrors run.sh,
# which builds the app with signing disabled then ad-hoc signs. Without this,
# the test targets demand a "Mac Development" cert that local machines lack.
TEST_OUTPUT=$(xcodebuild test \
    -scheme Olma \
    -configuration Debug \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath build \
    -clonedSourcePackagesDirPath SourcePackages \
    -skipPackagePluginValidation \
    -skipMacroValidation \
    "${ONLY_TESTING_ARGS[@]}" \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=NO \
    AD_HOC_CODE_SIGNING_ALLOWED=YES \
    DEVELOPMENT_TEAM="" \
    2>&1) || TEST_FAILED=1

if command -v xcpretty &> /dev/null; then
    echo "$TEST_OUTPUT" | xcpretty --test --color
else
    echo "$TEST_OUTPUT"
fi

if [[ -n "$TEST_FAILED" ]]; then
    echo ""
    echo "✗ QA FAILED — see failures above."
    exit 1
fi

echo ""
echo "✓ QA PASSED"
