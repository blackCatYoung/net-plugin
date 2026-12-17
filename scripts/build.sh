#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${1:-release}"
APP="$ROOT/dist/NetPlugin.app"
BUILD_ROOT="$ROOT/.build"

# Keep SwiftPM's caches inside the package. This also makes builds work in
# sandboxed automation environments where ~/Library and /var/folders are read-only.
export TMPDIR="$BUILD_ROOT/tmp"
export CLANG_MODULE_CACHE_PATH="$BUILD_ROOT/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD_ROOT/module-cache"
mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH" "$BUILD_ROOT/spm-cache"

SWIFT_FLAGS=(--disable-sandbox --cache-path "$BUILD_ROOT/spm-cache")

swift build --package-path "$ROOT" -c "$CONFIGURATION" "${SWIFT_FLAGS[@]}" --product NetPlugin
BIN_DIR="$(swift build --package-path "$ROOT" -c "$CONFIGURATION" "${SWIFT_FLAGS[@]}" --show-bin-path)"

echo "Assembling $APP"
if [[ "$APP" != "$ROOT/dist/NetPlugin.app" ]]; then
    echo "Refusing to remove unexpected path: $APP" >&2
    exit 1
fi
rm -rf "$APP"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
install -m 755 "$BIN_DIR/NetPlugin" "$APP/Contents/MacOS/NetPlugin"
install -m 644 "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
    install -m 644 "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

# Ad-hoc signing is enough for local use and keeps SMAppService happy on many
# machines; the app falls back to a LaunchAgent if the login item is rejected.
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 || {
    echo "warning: ad-hoc codesign failed; the app still runs locally" >&2
}

plutil -lint "$APP/Contents/Info.plist" >/dev/null
echo "Built $APP"
