#!/bin/sh
# Package Cutter as a standalone .app bundle and a terminal CLI.
# No Xcode required — pure SwiftPM release build assembled by hand.
#
# Produces:
#   dist/Cutter.app     double-clickable macOS app (drag to /Applications)
#   dist/cutter         the `cutter` command-line tool
#
# Requires ffmpeg/ffprobe at runtime (brew install ffmpeg) — not bundled.
set -e
cd "$(dirname "$0")/.."

APP_NAME="Cutter"
BUNDLE_ID="dev.kacper.cutter"
MIN_MACOS="14.0"
DIST="dist"
APP="$DIST/$APP_NAME.app"

echo "==> Release build"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/CutterApp" "$APP/Contents/MacOS/$APP_NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleDocumentTypes</key><array>
    <dict>
      <key>CFBundleTypeName</key><string>Movie</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSItemContentTypes</key>
      <array><string>public.movie</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Cutter Plan</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSItemContentTypes</key>
      <array><string>public.json</string></array>
    </dict>
  </array>
</dict></plist>
PLIST

# Ad-hoc sign so Gatekeeper nags less on this machine (not a real signature).
echo "==> Ad-hoc signing"
codesign --force --deep --sign - "$APP" 2>/dev/null || echo "   (codesign skipped)"

echo "==> Staging CLI"
cp "$BIN_DIR/cutter" "$DIST/cutter"

cat <<DONE

Built:
  $APP
  $DIST/cutter

Install (standalone app):
  cp -r "$APP" /Applications/

Install (terminal CLI, needs sudo for /usr/local/bin):
  sudo cp "$DIST/cutter" /usr/local/bin/cutter
  # or, no sudo, into a user bin already on PATH:
  cp "$DIST/cutter" ~/.local/bin/cutter

Runtime dependency: ffmpeg + ffprobe (brew install ffmpeg).
DONE
