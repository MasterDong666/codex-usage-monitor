#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/swift.sh build
/usr/bin/swiftc -swift-version 6 -parse-as-library -target arm64-apple-macosx14.0 -module-cache-path "$PWD/.build/ModuleCache" \
    -I .build/debug/Modules .build/debug/UsageCore.build/*.swift.o Tests/LiveFeed/Check.swift -lsqlite3 -o .build/live-feed
exec .build/live-feed
