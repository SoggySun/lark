#!/bin/bash
# Builds Canto.app into ./build and registers its right-click service.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Lark"

APP="build/Canto.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Lark"
cp Support/Info.plist "$APP/Contents/Info.plist"

# Finder / Dock icon, drawn by the app itself so it always matches the in-app mark.
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
"$BIN" --write-icon build/icon-1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# --- Signing --------------------------------------------------------------------------------------
# Release build (Sign in with Apple + iCloud sync): set both of these, see docs/Release.md
#   LARK_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   LARK_PROFILE=/path/to/Lark.provisionprofile
# Otherwise: a local build signed with a fixed identity rule (no cloud features).
if [ -n "${LARK_SIGN_IDENTITY:-}" ] && [ -n "${LARK_PROFILE:-}" ]; then
  cp "$LARK_PROFILE" "$APP/Contents/embedded.provisionprofile"
  codesign --force --deep --timestamp --options runtime \
    --entitlements Support/Lark-Release.entitlements \
    --sign "$LARK_SIGN_IDENTITY" "$APP"
  echo "Signed for release with: $LARK_SIGN_IDENTITY"
else
  # macOS ties permissions (Accessibility, Automation, Keychain) to the signing requirement. A plain
  # ad-hoc signature changes every build; this fixed rule doesn't. --options runtime = hardened runtime.
  codesign --force --deep --sign - \
    --options runtime \
    --entitlements Support/Lark.entitlements \
    --requirements '=designated => identifier "app.lark.reader"' \
    "$APP" >/dev/null
fi

# Register with Launch Services and refresh the Services (right-click) menu.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
/System/Library/CoreServices/pbs -update || true

echo "Built $(pwd)/$APP"
