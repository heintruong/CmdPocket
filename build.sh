#!/bin/sh
# Release build → build/CmdPocket.app → strip → sign → verify → zip → install to /Applications → relaunch.
# Usage: ./build.sh [--no-install]   (--no-install stops after build/sign/zip)
set -eu
cd "$(dirname "$0")"

INSTALL=1
[ "${1:-}" = "--no-install" ] && INSTALL=0
VERSION=1.0
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 0)
IDENTITY="CmdPocket Self-Signed"
APP=build/CmdPocket.app

swift build -c release --arch arm64 --product CmdPocket
BIN=$(swift build -c release --arch arm64 --show-bin-path)

rm -rf build
mkdir -p "$APP/Contents/MacOS"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Packaging/Info.plist > "$APP/Contents/Info.plist"
cp "$BIN/CmdPocket" "$APP/Contents/MacOS/CmdPocket"
strip -x "$APP/Contents/MacOS/CmdPocket"
# M5 (lid-closed helper) goes here: build --product CmdPocketHelper, copy it to Contents/MacOS/, copy
# Packaging/com.heintruong.cmdpocket.helper.plist to Contents/Library/LaunchDaemons/, strip -x, and sign it
# (inside-out, before the app) with: codesign -f -s "$ID" -o runtime -i com.heintruong.cmdpocket.helper <helper>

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

# Hardened runtime, no entitlements, no --deep (nested code is signed inside-out above).
codesign -f -s "$ID" -o runtime "$APP"
codesign --verify --strict "$APP"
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
