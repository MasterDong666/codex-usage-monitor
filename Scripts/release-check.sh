#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
name="Codex Radar"
cd dist
mkdir -p ../.build
function check_monitor_bundle() {
    local bundle="$1"
    local exe="$bundle/Contents/MacOS/CodexUsageMonitor"
    /usr/bin/plutil -lint "$bundle/Contents/Info.plist"
    /usr/bin/codesign --verify --strict --deep --verbose=2 "$bundle"
    [[ "$(/usr/bin/lipo -archs "$exe")" == "arm64" ]]
    [[ "$(/usr/bin/plutil -extract LSUIElement raw "$bundle/Contents/Info.plist")" == "true" ]]
    [[ -s "$bundle/Contents/Resources/AppIcon.icns" ]]
    [[ -x "$exe" ]]
    [[ "$(find "$bundle" -type f | wc -l | tr -d ' ')" == 4 ]]
    [[ -z "$(find "$bundle" -type l -print)" ]]
    if LC_ALL=C grep -aEq '/Users/|/var/folders/|/private/tmp/' "$exe"; then
        echo "Potential build path embedded in binary." >&2
        exit 1
    fi
    if find "$bundle" \( -name auth.json -o -name account.json -o -name '*.sqlite*' -o -name '*.jsonl' -o -name '*.log' -o -name '*.py' \) | grep .; then
        echo "Unexpected data in bundle." >&2
        return 1
    fi
    if strings "$exe" | grep -q "SMOKE PASSED"; then
        echo "Unexpected debug code." >&2
        return 1
    fi
    if otool -L "$exe" | tail -n +2 | grep -v -E '^[[:space:]]+(/usr/lib/|/System/Library/)'; then
        echo "Unexpected external dependency." >&2
        return 1
    fi
}
check_monitor_bundle "$name.app"
temp="$(mktemp -d "$PWD/../.build/check.XXXXXX")"
trap 'rm -rf "$temp"' EXIT
/usr/bin/ditto -x -k "$name.zip" "$temp"
check_monitor_bundle "$temp/$name.app"
/usr/bin/diff -qr "$name.app" "$temp/$name.app"
shasum -a 256 -c SHA256SUMS.txt
echo "Bundle and ZIP passed."
