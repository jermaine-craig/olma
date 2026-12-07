#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

fail() {
    echo "security check failed: $1" >&2
    exit 1
}

# Prefer a real ripgrep binary; fall back to `git grep` so the scan still runs
# (and stays fully enforced) on machines without ripgrep installed. `${commands[rg]}`
# only resolves a real executable on PATH — it is empty when `rg` is merely a shell
# function/shim, so we never mistake a shim for ripgrep and silently pass. CI uses
# ripgrep; a bare checkout (or a Mac that never `brew install`ed it) uses git grep.
typeset RG_BIN="${commands[rg]:-}"
command -v git >/dev/null 2>&1 || [[ -n "$RG_BIN" ]] || \
    fail "neither ripgrep nor git found — the scan cannot run its gates"

# Fail if `pattern` matches anywhere in the given rg-style args.
# Args: <pattern> <path...> [-g GLOB | -g '!GLOB']...  (ripgrep syntax). When a real
# ripgrep is present we use it directly; otherwise we translate the paths/globs into
# git pathspecs and use `git grep -P`, whose PCRE word-boundaries and char classes
# match ripgrep closely enough for these gates. Both paths cover tracked AND
# untracked-not-ignored files, so a brand-new unstaged violation is still caught.
require_no_matches() {
    local description="$1"
    local pattern="$2"
    shift 2

    local output rc
    if [[ -n "$RG_BIN" ]]; then
        if output="$("$RG_BIN" -n "$pattern" "$@" 2>/dev/null)"; then
            echo "$output" >&2
            fail "$description"
        fi
        return
    fi

    # --- git grep fallback: translate ripgrep args into git pathspecs ---
    local -a paths includes excludes pathspecs
    while (( $# )); do
        if [[ "$1" == "-g" ]]; then
            shift
            if [[ "$1" == '!'* ]]; then excludes+=("${1#\!}"); else includes+=("$1"); fi
        else
            paths+=("$1")
        fi
        shift
    done
    if (( ${#includes} )); then
        local d g
        for d in "${paths[@]}"; do
            for g in "${includes[@]}"; do
                pathspecs+=(":(glob)${d}/**/${g}")
            done
        done
    else
        pathspecs+=("${paths[@]}")
    fi
    local e
    for e in "${excludes[@]}"; do
        pathspecs+=(":(glob,exclude)${e}")
    done

    output="$(git grep --no-color --untracked -nP -e "$pattern" -- "${pathspecs[@]}" 2>/dev/null)" && rc=0 || rc=$?
    if (( rc == 0 )); then
        echo "$output" >&2
        fail "$description"
    elif (( rc > 1 )); then
        fail "git grep failed (rc=$rc) while checking: $description"
    fi
}

plutil -lint Olma/Olma.entitlements Olma/Olma-Release.entitlements Olma/Olma-Info.plist Olma/PrivacyInfo.xcprivacy >/dev/null
bash -n bundle.sh

[[ -f Olma/Utils/SecretsStore.swift ]] || fail "SecretsStore.swift is missing"
[[ -f Olma/Utils/SecureLogger.swift ]] || fail "SecureLogger.swift is missing"
[[ -f Olma/Services/SecureHTTPClient.swift ]] || fail "SecureHTTPClient.swift is missing"
[[ -f Olma/PrivacyInfo.xcprivacy ]] || fail "privacy manifest is missing"

require_no_matches "cloud API keys must not be stored in UserDefaults" \
    '@UserDefault\(key: "(openAIAPIKey|anthropicAPIKey|openRouterAPIKey)"' \
    Olma -g '*.swift'

require_no_matches "app code must not write raw console output outside SecureLogger" \
    '\bprint\(' \
    Olma -g '*.swift' -g '!**/SecureLogger.swift'

require_no_matches "transcription content must not be logged" \
    'Transcription result|transcription result|transcript:' \
    Olma -g '*.swift'

require_no_matches "cloud networking must go through SecureHTTPClient" \
    'URLSession\.shared|URLSession\(configuration:' \
    Olma/Services Olma/Engines -g '*.swift' -g '!**/SecureHTTPClient.swift'

require_no_matches "Olma.entitlements (Debug/permissive) must not include temporary security exceptions" \
    'temporary-exception|automation\.apple-events|com\.apple\.security\.get-task-allow|com\.apple\.security\.cs\.' \
    Olma/Olma.entitlements

require_no_matches "Olma-Release.entitlements (Release/locked) must not include temporary security exceptions or get-task-allow" \
    'temporary-exception|com\.apple\.security\.get-task-allow|com\.apple\.security\.cs\.' \
    Olma/Olma-Release.entitlements

require_no_matches "Info.plist must not allow arbitrary network loads" \
    'NSAllowsArbitraryLoads' \
    Olma -g '*.plist'

# Naming leaks: the app was renamed Whisper → Gist → Cone → Olma. The old names
# must never reach a user-facing surface (window titles, labels, copy). We scope
# this to *string literals* and bundled plists, NOT identifiers — internal type
# names like `GistDesign` aren't user-visible, and ripgrep's `\bGist\b` already
# won't match them (no word boundary inside `GistDesign`). Capitalised whole
# words only, so the English word "gist" in copy is fine. "Whisper" is excluded:
# it legitimately refers to OpenAI's Whisper engine in BYOK onboarding.
require_no_matches "old app names (Gist/Cone) must not leak into user-facing strings" \
    '"[^"\n]*\b(Gist|Cone)\b[^"\n]*"' \
    Olma -g '*.swift'

require_no_matches "old app names (Gist/Cone) must not appear in bundled plists" \
    '\b(Gist|Cone)\b' \
    Olma -g '*.plist'

echo "security checks passed"
