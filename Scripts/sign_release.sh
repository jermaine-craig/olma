#!/bin/zsh

# Signs a release artifact (zip or DMG) with Sparkle's EdDSA private key from
# the macOS login keychain (stored by `generate_keys`). Prints the
# `sparkle:edSignature` + `length` attributes ready to paste into the
# `<enclosure>` element of an appcast entry.
#
# Usage:  ./Scripts/sign_release.sh path/to/Olma-X.Y.Z.dmg
#
# Prereqs:
#   1. Sparkle SPM package resolved (so `sign_update` exists somewhere).
#   2. EdDSA private key in login keychain (one-time `generate_keys` run).

set -e

ARTIFACT="${1:-}"
if [[ -z "$ARTIFACT" || ! -f "$ARTIFACT" ]]; then
    echo "Usage: $0 <path-to-zip-or-dmg>" >&2
    exit 1
fi

# Prefer the Xcode-managed Sparkle artifact (where the user usually adds it
# via File > Add Package Dependencies). Fall back to the repo-local
# SourcePackages folder that bundle.sh / run.sh use when xcodebuild resolves.
# null_glob: a DerivedData glob with no match must expand to nothing, not abort
# the script under `set -e` (the repo-local fallbacks below are the real path).
setopt local_options null_glob
SIGN_TOOL=""
for candidate in \
    "$HOME"/Library/Developer/Xcode/DerivedData/Olma-*/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update \
    ./SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update \
    ./SourcePackages/checkouts/Sparkle/bin/sign_update; do
    if [[ -x "$candidate" ]]; then
        SIGN_TOOL="$candidate"
        break
    fi
done

if [[ -z "$SIGN_TOOL" ]]; then
    echo "Could not locate Sparkle's sign_update tool." >&2
    echo "Resolve the Sparkle SPM package first (Xcode > File > Add Package Dependencies)." >&2
    exit 1
fi

"$SIGN_TOOL" "$ARTIFACT"
