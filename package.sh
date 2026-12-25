#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"
VERSION="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)"
ARCH="$(uname -m)"
if [[ "$ARCH" != "arm64" ]]; then echo "This release is Apple Silicon (arm64) only." >&2; exit 1; fi
mkdir -p "$ROOT/build/releases"
WORK="$(/usr/bin/mktemp -d "$ROOT/build/release-work.XXXXXX")"
STAGE="$WORK/dmg-root"
ATTACH_PLIST="$WORK/attach.plist"
MOUNT=""
DMG="$ROOT/build/releases/FloatMonitor-v${VERSION}-macos-${ARCH}.dmg"
if [[ -e "$DMG" || -e "$DMG.sha256" ]]; then echo "Release asset already exists: $DMG" >&2; exit 1; fi
mkdir -p "$STAGE"
APP="$(./build.sh "$WORK/build")"
"$APP/Contents/MacOS/FloatMonitor" --self-test
/usr/bin/codesign --verify --deep --strict "$APP"
/usr/bin/ditto "$APP" "$STAGE/浮光监控.app"
/bin/ln -s /Applications "$STAGE/Applications"
/usr/bin/hdiutil create -volname "浮光监控 v${VERSION}" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
/usr/bin/hdiutil verify "$DMG"
mounted=0
trap 'if [[ "$mounted" == 1 ]]; then /usr/bin/hdiutil detach "$MOUNT" >/dev/null || true; fi' EXIT
/usr/bin/hdiutil attach -readonly -nobrowse -noautoopen -plist "$DMG" > "$ATTACH_PLIST"
MOUNT="$(/usr/bin/python3 -c 'import plistlib,sys; d=plistlib.load(open(sys.argv[1],"rb")); print(next(x["mount-point"] for x in d["system-entities"] if "mount-point" in x))' "$ATTACH_PLIST")"
mounted=1
MOUNT_APP="$MOUNT/浮光监控.app"
/usr/bin/codesign --verify --deep --strict "$MOUNT_APP"
/usr/bin/plutil -lint "$MOUNT_APP/Contents/Info.plist"
test "$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$MOUNT_APP/Contents/Info.plist")" = "$VERSION"
test "$(/usr/libexec/PlistBuddy -c "Print LSMinimumSystemVersion" "$MOUNT_APP/Contents/Info.plist")" = "13.0"
test "$(/usr/bin/readlink "$MOUNT/Applications")" = "/Applications"
test "$(/usr/bin/lipo -archs "$MOUNT_APP/Contents/MacOS/FloatMonitor")" = "arm64"
BUILD_INFO="$(/usr/bin/xcrun vtool -show-build "$MOUNT_APP/Contents/MacOS/FloatMonitor")"
printf '%s\n' "$BUILD_INFO"
grep -qE '^[[:space:]]*minos 13\.0$' <<< "$BUILD_INFO"
/usr/bin/hdiutil detach "$MOUNT"
mounted=0
(cd "$ROOT/build/releases" && /usr/bin/shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256" && /usr/bin/shasum -a 256 -c "$(basename "$DMG").sha256")
printf 'DMG: %s\nSHA256: %s.sha256\n' "$DMG" "$DMG"
