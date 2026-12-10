#!/bin/bash
# Builds TouchBarLayers.app into build/. Only swiftc from Xcode, no dependencies.
# Universal binary: Apple Silicon (arm64) + Intel (x86_64), macOS 12+.
# TBL_ARCHS="arm64" ./scripts/build-app.sh builds a single architecture.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/TouchBarLayers.app"
MIN_MACOS="12.0"
ARCHS="${TBL_ARCHS:-arm64 x86_64}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$ROOT/app/Info.plist" "$APP/Contents/Info.plist"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SLICES=()
for arch in $ARCHS; do
  swiftc -O -target "$arch-apple-macos$MIN_MACOS" "$ROOT"/app/Sources/*.swift -o "$TMP/TouchBarLayers-$arch"
  SLICES+=("$TMP/TouchBarLayers-$arch")
done
lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/TouchBarLayers"
codesign --force --sign - "$APP" >/dev/null
echo "$APP"
