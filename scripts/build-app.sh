#!/bin/bash
# Builds PixSnap with SwiftPM and wraps the binary into build/app.noindex/PixSnap.app.
# Usage: scripts/build-app.sh [debug|release] [--run]
set -euo pipefail

CONFIG="${1:-debug}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/app.noindex/PixSnap.app"

cd "$ROOT"
# Release builds run on both Apple silicon and Intel Macs.
ARCHS=()
[[ "$CONFIG" == "release" ]] && ARCHS=(--arch arm64 --arch x86_64)
swift build -c "$CONFIG" ${ARCHS[@]+"${ARCHS[@]}"}
BIN_DIR="$(swift build -c "$CONFIG" ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/PixSnap" "$APP/Contents/MacOS/PixSnap"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# A stable signing identity keeps the Screen Recording permission across rebuilds.
# Falls back to ad-hoc signing ("-"), which makes macOS ask for permission again after every build.
IDENTITY="${PIXSNAP_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')}"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed with: ${IDENTITY:-ad-hoc})"

if [[ "${2:-}" == "--run" ]]; then
    pkill -x PixSnap 2>/dev/null || true
    # Opening while the old instance is still shutting down fails with LaunchServices error -600.
    for _ in {1..30}; do
        pgrep -x PixSnap >/dev/null || break
        sleep 0.1
    done
    open "$APP"
fi

# This development copy shares the installed app's bundle ID. Left registered with Launch Services,
# it shows up as a second PixSnap (Launchpad, "Open With", app lists) next to /Applications/PixSnap.app.
# Unregistering doesn't affect a running copy, and `open` registers it again when needed. A copy
# that's starting registers itself as it finishes launching, so after --run this waits a few
# seconds, in the background.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [[ "${2:-}" == "--run" ]]; then
    ( sleep 5; "$LSREGISTER" -u "$APP" ) >/dev/null 2>&1 &
else
    "$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
fi
