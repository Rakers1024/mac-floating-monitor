#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
BUILD_DIR="${1:-build}"
APP="$BUILD_DIR/浮光监控.app"
mkdir -p "$APP/Contents/MacOS" "$BUILD_DIR/module-cache"
ARCH="$(uname -m)"
xcrun swiftc -swift-version 5 -O -target "${ARCH}-apple-macosx13.0" -module-cache-path "$BUILD_DIR/module-cache" -framework AppKit -framework IOKit Sources/*.swift -o "$APP/Contents/MacOS/FloatMonitor"
cp Info.plist "$APP/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$APP" >/dev/null
printf '%s\n' "$(cd "$BUILD_DIR" && pwd)/浮光监控.app"
