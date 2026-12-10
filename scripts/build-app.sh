#!/bin/bash
# Builds AIUsageTracker.app (with its widget extension) into build/. Only swiftc from Xcode, no dependencies.
# Universal binary: Apple Silicon (arm64) + Intel (x86_64), macOS 12+.
# AIUSAGE_ARCHS="arm64" ./scripts/build-app.sh builds a single architecture.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/AIUsageTracker.app"
MIN_MACOS="12.0"
ARCHS="${AIUSAGE_ARCHS:-arm64 x86_64}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$ROOT/app/Info.plist" "$APP/Contents/Info.plist"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SLICES=()
for arch in $ARCHS; do
  swiftc -O -target "$arch-apple-macos$MIN_MACOS" "$ROOT"/app/Sources/*.swift -o "$TMP/AIUsageTracker-$arch"
  SLICES+=("$TMP/AIUsageTracker-$arch")
done
lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/AIUsageTracker"

# Notification Centre widget (WidgetKit extension, macOS 13+), sandboxed, embedded in the app.
WX="$APP/Contents/PlugIns/LimitsWidget.appex"
mkdir -p "$WX/Contents/MacOS"
cp "$ROOT/app/Widget/Info.plist" "$WX/Contents/Info.plist"
# macOS caches the widget's description per bundle version: a new version per build makes it re-read.
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(date +%Y%m%d%H%M%S)" "$WX/Contents/Info.plist"
WSLICES=()
for arch in $ARCHS; do
  # Extensions start in Foundation's NSExtensionMain (Xcode adds this flag for extension targets).
  swiftc -O -parse-as-library -application-extension -target "$arch-apple-macos13.0" \
    -Xlinker -e -Xlinker _NSExtensionMain \
    "$ROOT"/app/Widget/*.swift -o "$TMP/LimitsWidget-$arch"
  WSLICES+=("$TMP/LimitsWidget-$arch")
done
lipo -create "${WSLICES[@]}" -output "$WX/Contents/MacOS/LimitsWidget"
codesign --force --sign - --entitlements "$ROOT/app/Widget/LimitsWidget.entitlements" "$WX" >/dev/null

codesign --force --sign - "$APP" >/dev/null
echo "$APP"
