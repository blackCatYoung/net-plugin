#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/.build"
ICONSET="$ROOT/Resources/AppIcon.iconset"
MASTER="$ROOT/Resources/icon-1024.png"
OUTPUT="$ROOT/Resources/AppIcon.icns"

mkdir -p "$BUILD/tmp" "$BUILD/module-cache" "$BUILD/spm-cache"
export TMPDIR="$BUILD/tmp"
export CLANG_MODULE_CACHE_PATH="$BUILD/module-cache"

echo "Building icon generator"
swiftc \
    -O \
    -module-cache-path "$BUILD/module-cache" \
    -framework AppKit \
    "$ROOT/scripts/generate-icon.swift" \
    -o "$BUILD/generate-icon"

echo "Rendering master artwork"
"$BUILD/generate-icon" "$MASTER"

if [[ "$ICONSET" != "$ROOT/Resources/AppIcon.iconset" ]]; then
    echo "Refusing to remove unexpected path: $ICONSET" >&2
    exit 1
fi
rm -rf "$ICONSET"
mkdir -p "$ICONSET"

emit() {
    local size="$1"
    local name="$2"
    sips -z "$size" "$size" "$MASTER" --out "$ICONSET/$name" >/dev/null
}

emit 16   icon_16x16.png
emit 32   icon_16x16@2x.png
emit 32   icon_32x32.png
emit 64   icon_32x32@2x.png
emit 128  icon_128x128.png
emit 256  icon_128x128@2x.png
emit 256  icon_256x256.png
emit 512  icon_256x256@2x.png
emit 512  icon_512x512.png
cp "$MASTER" "$ICONSET/icon_512x512@2x.png"

iconutil -c icns "$ICONSET" -o "$OUTPUT"
rm -rf "$ICONSET"
echo "Wrote $OUTPUT"
