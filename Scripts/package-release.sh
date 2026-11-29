#!/usr/bin/env bash
# Build a release Pulse.app and package it as a GitHub release asset.
#
# Usage: bash Scripts/package-release.sh [version]
#
# Produces, under dist/:
#   Pulse-<version>-macos-<arch>.zip   ditto archive; preserves resource forks
#                                       and the code signature
#   Pulse-<version>-SHA256SUMS         sha256 of the archive
#
# Build the asset only from a committed tag, so the version in Info.plist and
# the version passed here are both part of the released tree.
set -euo pipefail

VERSION="${1:?usage: package-release.sh <version>}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

echo "==> Building release ($VERSION)"
bash Scripts/build-app.sh release

echo "==> Checking Info.plist version"
python3 - "$ROOT/Resources/Info.plist" "$VERSION" <<'PY'
import plistlib, sys
path, expected = sys.argv[1], sys.argv[2]
with open(path, "rb") as f:
    bundle = plistlib.load(f)
actual = bundle["CFBundleShortVersionString"]
if actual != expected:
    raise SystemExit(
        f"Resources/Info.plist reports {actual}, expected {expected}; "
        "update the version before packaging."
    )
print(f"    CFBundleShortVersionString: {actual} ({bundle['CFBundleVersion']})")
PY

APP="$ROOT/build/Pulse.app"
ARCHES="$(lipo -archs "$APP/Contents/MacOS/Pulse" 2>/dev/null || true)"
case "$ARCHES" in
    *arm64*x86_64*|*x86_64*arm64*) ARCH="universal" ;;
    *arm64*) ARCH="arm64" ;;
    *) ARCH="x86_64" ;;
esac

STAGE="dist/Pulse-$VERSION-macos-$ARCH.zip"
SUMS="dist/Pulse-$VERSION-SHA256SUMS"
mkdir -p dist
rm -f "$STAGE" "$SUMS"

echo "==> Packaging $STAGE ($ARCH)"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$STAGE"

# shasum writes "<hash>  <filename>" in the current directory.
( cd dist && shasum -a 256 "$(basename "$STAGE")" ) > "$SUMS"

echo
echo "Packaged: $ROOT/$STAGE"
echo "Checksum: $ROOT/$SUMS"
echo "Upload both to the GitHub release for tag v$VERSION."
