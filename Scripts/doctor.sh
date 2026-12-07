#!/bin/zsh
# Olma dev-environment doctor.
#
# Checks that the tools the build, tests, and local gates need are actually
# present, so failures show up as one clear "install this" line instead of a
# confusing mid-build error (e.g. the security scan fail-closing because no real
# ripgrep is installed). Mirrors the prerequisites in Readme.md.
#
#   Scripts/doctor.sh          # report; non-zero exit if a REQUIRED tool is missing
#
# Required tools block a build. Recommended tools only affect convenience/speed
# (e.g. ripgrep makes the security scan faster; without it the scan uses git grep).

set -uo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)"

missing_required=0
missing_recommended=0

# check <kind:required|recommended> <name> <probe-cmd> <install-hint>
check() {
    local kind="$1" name="$2" probe="$3" hint="$4"
    if eval "$probe" >/dev/null 2>&1; then
        printf '  \033[32m✓\033[0m %-12s %s\n' "$name" "$(eval "$probe" 2>/dev/null | head -1)"
    else
        if [[ "$kind" == required ]]; then
            printf '  \033[31m✗\033[0m %-12s MISSING (required) — %s\n' "$name" "$hint"
            missing_required=$((missing_required + 1))
        else
            printf '  \033[33m•\033[0m %-12s missing (recommended) — %s\n' "$name" "$hint"
            missing_recommended=$((missing_recommended + 1))
        fi
    fi
}

echo "\nOlma dev doctor — checking toolchain\n"

# Required to build / sign / test the app.
check required xcodebuild "xcodebuild -version 2>/dev/null | head -1" "install Xcode from the App Store"
check required cmake      "cmake --version 2>/dev/null | head -1"     "brew install cmake"
check required cargo      "cargo --version"                          "brew install rust"
check required ruby       "ruby --version"                           "brew install ruby"
check required xcpretty   "xcpretty --version"                       "gem install xcpretty"
check required git        "git --version"                            "comes with Xcode CLT: xcode-select --install"

# Required for the QA / release / audit tooling in Scripts/.
check required python3    "python3 --version"                        "brew install python"
check required gh         "gh --version 2>/dev/null | head -1"       "brew install gh   (then: gh auth login)"

# libomp is a header/dylib, not a CLI — probe the Homebrew install path.
check required libomp     "test -e /opt/homebrew/opt/libomp/lib/libomp.dylib -o -e /usr/local/opt/libomp/lib/libomp.dylib && echo 'libomp present'" "brew install libomp"

# Recommended: speeds up the security scan. Must be a real binary, not a shell
# shim — `command -v` would be fooled by a function, so probe the executable.
check recommended ripgrep "rg --version 2>/dev/null | head -1; test -n \"\${commands[rg]:-}\"" "brew install ripgrep  (security scan falls back to git grep without it)"

echo
if (( missing_required > 0 )); then
    echo "\033[31m$missing_required required tool(s) missing — install them before building.\033[0m"
    exit 1
fi
if (( missing_recommended > 0 )); then
    echo "\033[33mAll required tools present. $missing_recommended recommended tool(s) missing (non-blocking).\033[0m"
else
    echo "\033[32mAll tools present. You're good to build.\033[0m"
fi
exit 0
