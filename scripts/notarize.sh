#!/bin/bash
# Notarizes and staples a release build so it opens on other Macs without warnings.
# One-time: xcrun notarytool store-credentials lark-notary --apple-id YOU@example.com --team-id TEAMID
set -euo pipefail
cd "$(dirname "$0")/.."
APP=build/Canto.app
ZIP=build/Canto.zip
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile lark-notary --wait
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"
ditto -c -k --keepParent "$APP" build/Canto-release.zip
echo "Ready to share: build/Canto-release.zip"
