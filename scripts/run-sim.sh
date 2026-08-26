#!/usr/bin/env bash
# Build, install and launch HankReads in the simulator.
#
# Optionally points the app at a running hankreadsd without typing anything
# into Settings — UserDefaults reads NSArgumentDomain, so `-serverHost …`
# overrides the stored values for this launch only.
#
#   ./scripts/run-sim.sh                          # just launch
#   ./scripts/run-sim.sh 127.0.0.1 8780 <token>   # launch pointed at a server
set -euo pipefail
cd "$(dirname "$0")/.."

SIM_NAME="${SIM_NAME:-iPhone 17 Pro}"
SIM_ID=$(xcrun simctl list devices available \
    | grep "$SIM_NAME (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')

if [ -z "$SIM_ID" ]; then
    echo "No simulator named '$SIM_NAME'. Set SIM_NAME to one from:" >&2
    xcrun simctl list devices available | grep -i iphone >&2
    exit 1
fi

echo "==> simulator $SIM_NAME ($SIM_ID)"

# Boot and show the Simulator *before* building. The build takes long enough
# that a double-clicked shortcut would otherwise look like it did nothing.
xcrun simctl boot "$SIM_ID" 2>/dev/null || true
open -a Simulator

echo "==> building"
xcodegen generate >/dev/null

# Capture the build rather than piping to grep: a pipe would hand the exit
# status to grep and hide a failed build from the desktop launcher.
BUILD_LOG=$(mktemp -t hankreads-build)
trap 'rm -f "$BUILD_LOG"' EXIT

if ! xcodebuild -project HankReads.xcodeproj -scheme HankReads \
        -configuration Debug -destination "id=$SIM_ID" build \
        >"$BUILD_LOG" 2>&1; then
    echo "BUILD FAILED" >&2
    grep -E "error:" "$BUILD_LOG" >&2 || tail -40 "$BUILD_LOG" >&2
    exit 1
fi
echo "==> build succeeded"

APP=$(xcodebuild -project HankReads.xcodeproj -scheme HankReads -configuration Debug \
    -destination "id=$SIM_ID" -showBuildSettings 2>/dev/null \
    | awk -F' = ' '/ CODESIGNING_FOLDER_PATH =/{print $2; exit}')

if [ -z "${APP:-}" ] || [ ! -d "$APP" ]; then
    echo "Couldn't find the built HankReads.app" >&2
    exit 1
fi

# Reinstalling preserves the app's data container, so the server details typed
# into Settings survive.
xcrun simctl terminate "$SIM_ID" com.hank.HankReads 2>/dev/null || true
xcrun simctl install "$SIM_ID" "$APP"

if [ $# -ge 3 ]; then
    echo "==> pointing at $1:$2"
    xcrun simctl launch "$SIM_ID" com.hank.HankReads \
        -serverHost "$1" -serverPort "$2" -serverToken "$3"
else
    xcrun simctl launch "$SIM_ID" com.hank.HankReads
fi
