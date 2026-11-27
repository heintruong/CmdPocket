#!/bin/sh
# Release build → build/CmdPocket.app → strip → sign → verify → zip → install to /Applications → relaunch.
# Usage: ./build.sh [--no-install]   (--no-install stops after build/sign/zip)
set -eu
cd "$(dirname "$0")"

INSTALL=1
[ "${1:-}" = "--no-install" ] && INSTALL=0
VERSION=1.0.5
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 0)
IDENTITY="CmdPocket Self-Signed"
APP=build/CmdPocket.app

swift build -c release --arch arm64 --product CmdPocket
swift build -c release --arch arm64 --product CmdPocketHelper
BIN=$(swift build -c release --arch arm64 --show-bin-path)

rm -rf "$APP" build/CmdPocket.zip  # keep build/AppIcon.icns (cached)
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchDaemons"
# App icon: rendered by CoreGraphics, regenerated only when the script changed.
if [ ! -f build/AppIcon.icns ] || [ Packaging/make-icon.swift -nt build/AppIcon.icns ]; then
    rm -rf build/AppIcon.iconset
    swift Packaging/make-icon.swift build/AppIcon.iconset
    iconutil -c icns -o build/AppIcon.icns build/AppIcon.iconset
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Packaging/Info.plist > "$APP/Contents/Info.plist"
HELPER="$APP/Contents/MacOS/CmdPocketHelper"
cp "$BIN/CmdPocket" "$APP/Contents/MacOS/CmdPocket"
cp "$BIN/CmdPocketHelper" "$HELPER"
cp Packaging/com.heintruong.cmdpocket.helper.plist "$APP/Contents/Library/LaunchDaemons/"
strip -x "$APP/Contents/MacOS/CmdPocket" "$HELPER"

if security find-identity -v -p codesigning | grep -q "\"$IDENTITY\""; then
    ID="$IDENTITY"
else
    ID=-
    cat >&2 <<EOF

!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
!! WARNING: signing identity "$IDENTITY" not found → AD-HOC signature.
!!  - macOS forgets the Accessibility / Screen Recording grants on every build.
!!  - "Run with lid closed" (privileged helper) is unavailable.
!! Fix once: scripts/setup-signing-identity.sh   (asks for your login password)
!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!

EOF
fi

# Hardened runtime, no --deep: inside-out, helper first (its identifier is what launchd and the helper's own caller
# check rely on), then the app. The app's only entitlement is the camera (QR scan for 2FA); the helper has none.
codesign -f -s "$ID" -o runtime -i com.heintruong.cmdpocket.helper "$HELPER"
codesign -f -s "$ID" -o runtime --entitlements Packaging/CmdPocket.entitlements "$APP"
codesign --verify --strict "$HELPER"
codesign --verify --strict "$APP"
[ "$ID" != - ] || echo "Lid-closed mode (privileged helper): UNAVAILABLE in this ad-hoc build — the helper refuses every caller." >&2
ditto -c -k --keepParent "$APP" build/CmdPocket.zip
echo "Built $APP ($(du -sk "$APP" | cut -f1) KB, signed: $ID), zip: build/CmdPocket.zip ($(du -sk build/CmdPocket.zip | cut -f1) KB)"

[ "$INSTALL" = 1 ] || exit 0

# Graceful quit (SIGTERM → NSApp.terminate → module cleanup), wait ≤ 3 s, then replace and relaunch.
if pkill -TERM -x CmdPocket; then
    i=0
    while pgrep -x CmdPocket >/dev/null && [ $i -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
    pgrep -x CmdPocket >/dev/null && echo "CmdPocket did not quit within 3 s" >&2 && exit 1
fi
rm -rf /Applications/CmdPocket.app
ditto "$APP" /Applications/CmdPocket.app
open /Applications/CmdPocket.app
echo "Installed and launched /Applications/CmdPocket.app"
