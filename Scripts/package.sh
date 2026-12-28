#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
name="Codex Radar"
dest="$PWD/dist"
stage="$PWD/.build/packaging"
mkdir -p "$dest" "$stage"
if [[ "$(uname -m)" != "arm64" ]]; then
    echo "Please build natively on Apple Silicon." >&2
    exit 1
fi
Scripts/swift.sh build --configuration release
if [[ ! -f "$stage/AppIcon.icns" || Scripts/Icon.swift -nt "$stage/AppIcon.icns" ]]; then
/usr/bin/swiftc -module-cache-path "$PWD/.build/ModuleCache" Scripts/Icon.swift -o .build/draw-icon
.build/draw-icon "$stage/AppIcon.iconset"
iconutil --convert icns "$stage/AppIcon.iconset" --output "$stage/AppIcon.icns"
fi
# Never carry files from a prior build into a signed release.
work="$(mktemp -d "$stage/clean.XXXXXX")"
bundle="$work/$name.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp Resources/Info.plist "$bundle/Contents/Info.plist"
cp "$stage/AppIcon.icns" "$bundle/Contents/Resources/AppIcon.icns"
cp .build/release/CodexUsageMonitor "$bundle/Contents/MacOS/"
strip -x "$bundle/Contents/MacOS/CodexUsageMonitor"
plutil -lint "$bundle/Contents/Info.plist"
codesign --force --options runtime --sign - --timestamp=none "$bundle"
codesign --verify --deep --strict --verbose=2 "$bundle"
if [[ -e "$dest/$name.app" ]]; then
    mv "$dest/$name.app" "$stage/previous-$(uuidgen).app"
fi
ditto "$bundle" "$dest/$name.app"
# Strip extended fields including local Unix owner information.
(cd "$dest" && /usr/bin/zip -Xqr "$work/$name.zip" "$name.app")
mv "$work/$name.zip" "$dest/$name.zip"
file "$dest/$name.app/Contents/MacOS/CodexUsageMonitor"
(cd "$dest" && shasum -a 256 "$name.zip" > SHA256SUMS.txt)
