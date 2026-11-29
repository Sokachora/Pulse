#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-release}"
cd "$ROOT"

echo "==> Building Pulse ($CONFIG)"
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
APP="$ROOT/build/Pulse.app"

echo "==> Bundling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Pulse" "$APP/Contents/MacOS/Pulse"
chmod +x "$APP/Contents/MacOS/Pulse"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Build an .icns from the 1024px source. If the tools are unavailable the app
# still works with the generic icon.
if [[ -f "$ROOT/Resources/AppIcon.png" ]] && command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
    ICONSET="$ROOT/build/AppIcon.iconset"
    rm -rf "$ICONSET"
    mkdir -p "$ICONSET"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$ROOT/Resources/AppIcon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null 2>&1 || true
        sips -z "$((size * 2))" "$((size * 2))" "$ROOT/Resources/AppIcon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null 2>&1 || true
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" >/dev/null 2>&1 || true
fi

# Local ad-hoc signing. Replace with a Developer ID identity when distributing.
if /usr/bin/codesign --force --deep --sign - "$APP" >/dev/null 2>&1; then
    echo "==> Ad-hoc signed"
else
    echo "==> codesign skipped (app can still run locally)"
fi

echo
echo "Built: $APP"
echo "Run:   open \"$APP\""
echo "Probe: \"$APP/Contents/MacOS/Pulse\" --probe"
