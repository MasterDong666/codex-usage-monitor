#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/swift.sh build
out=".build/NativeChecks.app/Contents"
mkdir -p "$out/MacOS"
cp Resources/Info.plist "$out/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier org.codexradar.community.monitor.NativeChecks" "$out/Info.plist"
swiftc -swift-version 6 -parse-as-library -target arm64-apple-macosx14.0 -module-cache-path "$PWD/.build/ModuleCache" \
    -I .build/debug/Modules .build/debug/Monitor.build/*.swift.o .build/debug/UsageCore.build/*.swift.o \
    Tests/NativeChecks/*.swift -lsqlite3 -o "$out/MacOS/CodexUsageMonitor"
codesign --force -s - .build/NativeChecks.app
exec "$out/MacOS/CodexUsageMonitor"
