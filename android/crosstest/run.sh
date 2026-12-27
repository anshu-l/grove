#!/bin/bash
# The phone app's real storage, sync engine and HTTP client against the real Mac app, on this Mac only (127.0.0.1).
# Usage: crosstest/run.sh <folder for temporary files> [Grove.app]
# Reads ../mac and changes nothing there. Starts its own copy of the app on a temporary task file and quits only that one.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
MAC="$HERE/../../mac"
WORK="$(mkdir -p "$1" && cd "$1" && pwd)"
APP="${2:-$MAC/dist/Grove.app}"
ROOT="$WORK"; . "$MAC/support/flags.sh" # its helper files go to $WORK/.build
swiftc -swift-version 5 -j 2 ${PLAIN[@]+"${PLAIN[@]}"} "$MAC"/Sources/GroveCore/*.swift "$HERE/main.swift" -lsqlite3 -o "$WORK/mac-side"
cd "$HERE/.."
GROVE_MAC_SIDE="$WORK/mac-side" GROVE_MAC_APP="$APP/Contents/MacOS/Grove" GROVE_WORK="$WORK" \
  "${GRADLE:-./gradlew}" :app:testDebugUnitTest --tests app.grove.RealMacTest --rerun --console=plain
