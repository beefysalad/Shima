#!/usr/bin/env bash
# Build release binaries and assemble signed dist/Shima.app. No Xcode project needed.
set -euo pipefail
cd "$(dirname "$0")/.."
# Keep local rebuilds on one identity so macOS can retain privacy permissions.
# The per-checkout setting stays in .git/config, never in the shared source.
SIGN_ID="${SHIMA_SIGN_ID:-$(git config --local --get shima.signingIdentity || true)}"
SIGN_ID="${SIGN_ID:--}"

swift build -c release
BIN="$(swift build -c release --show-bin-path)"

APP="dist/Shima.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Shima" "$APP/Contents/MacOS/Shima"
cp "$BIN/ShimaUpdater" "$APP/Contents/MacOS/ShimaUpdater"
cp "$BIN/shimactl" "$APP/Contents/MacOS/shimactl"
cp Sources/Shima/Resources/*.png "$APP/Contents/Resources/"
cp assets/branding/shima.icns "$APP/Contents/Resources/shima.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Shima</string>
    <key>CFBundleDisplayName</key><string>Shima</string>
    <key>CFBundleIdentifier</key><string>local.shima</string>
    <key>CFBundleExecutable</key><string>Shima</string>
    <key>CFBundleIconFile</key><string>shima.icns</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>0.1.15</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>local.shima.spotify</string>
            <key>CFBundleURLSchemes</key><array><string>shima-spotify</string></array>
        </dict>
    </array>
    <key>NSBluetoothAlwaysUsageDescription</key><string>shima shows a brief banner when a Bluetooth device connects.</string>
    <key>NSCameraUsageDescription</key><string>shima shows a live camera preview while the Camera tab is open.</string>
    <key>NSCalendarsFullAccessUsageDescription</key><string>shima shows your calendar events while the Calendar tab is open.</string>
    <key>NSRemindersFullAccessUsageDescription</key><string>shima shows due reminders and lets you complete them from the Calendar tab.</string>
    <key>NSAppleEventsUsageDescription</key><string>shima shows what Spotify is playing and sends it play, pause, next and previous when you click the island's buttons.</string>
</dict>
</plist>
PLIST

# Desktop OAuth client configuration is supplied by the release builder, never hard-coded.
# Desktop client secrets are public-client configuration, not a security boundary.
python3 - "$APP/Contents/Info.plist" <<'PYCONFIG'
import os, plistlib, sys
path = sys.argv[1]
with open(path, 'rb') as f:
    info = plistlib.load(f)
for env, key in [('SHIMA_GOOGLE_CLIENT_ID', 'ShimaGoogleClientID'),
                 ('SHIMA_GOOGLE_CLIENT_SECRET', 'ShimaGoogleClientSecret')]:
    if os.environ.get(env):
        info[key] = os.environ[env]
with open(path, 'wb') as f:
    plistlib.dump(info, f)
PYCONFIG

codesign --force --timestamp=none -s "$SIGN_ID" "$APP/Contents/MacOS/ShimaUpdater"
codesign --force --timestamp=none -s "$SIGN_ID" "$APP/Contents/MacOS/shimactl"
codesign --force --timestamp=none -s "$SIGN_ID" "$APP"
echo "signed with: $SIGN_ID"
echo "Built $APP"
