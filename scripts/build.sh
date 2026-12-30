#!/bin/bash
# Builds the app into dist/pipden.app. The engine (xcframework) must already exist (scripts/engine.sh).
set -euo pipefail
cd "$(dirname "$0")/.."

ENGINE=vendor/ghostty
[ -d "$ENGINE/macos/GhosttyKit.xcframework" ] || { echo "The engine is missing. Build it first: scripts/engine.sh" >&2; exit 1; }

APP=dist/pipden.app
if pgrep -a -f "/$APP/Contents/MacOS/pipden" >/dev/null; then echo "$APP is running. Quit it and try again." >&2; exit 1; fi
# PIPDEN_RELEASE=1: a build for other people, without test settings and the debug command.
FLAGS=(-Xswiftc -DTESTING); [ -z "${PIPDEN_RELEASE:-}" ] || FLAGS=()
swift build -c release "${FLAGS[@]+"${FLAGS[@]}"}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/ghostty"
cp .build/release/pipden "$APP/Contents/MacOS/pipden"
cp .build/release/pipden-cli "$APP/Contents/Helpers/pipden"
cp config.ghostty art/*.json art/pipden.icns "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/logos" && cp logos/*.png "$APP/Contents/Resources/logos/"   # trademarks of their owners, see NOTICE.md
cp THIRD_PARTY_NOTICES.txt "$APP/Contents/Resources/"   # scripts/notices.py
cp -R "$ENGINE/zig-out/share/ghostty/themes" "$ENGINE/zig-out/share/ghostty/shell-integration" "$APP/Contents/Resources/ghostty/"
# Palette 172 is our warning yellow in every theme, so the status line under the prompt matches the usage bars in the sidebar (owner, 2026-12-16).
/usr/bin/python3 - "$APP/Contents/Resources/ghostty/themes" <<'PY'
import os, re, sys
light, dark = ["#%02x%02x%02x" % tuple(map(int, m)) for m in re.findall(r"\bwarn: \.init\(r: (\d+), g: (\d+), b: (\d+)\)", open("Sources/pipden/UI/Tokens.swift").read())]
for name in os.listdir(sys.argv[1]):
    path = os.path.join(sys.argv[1], name)
    ground = re.search(r"^background\s*=\s*#?([0-9a-fA-F]{6})", open(path).read(), re.M)
    if not ground: sys.exit("no background colour in theme " + name)
    r, g, b = bytes.fromhex(ground[1])
    with open(path, "a") as f: f.write("\npalette = 172=%s\n" % (dark if 0.299 * r + 0.587 * g + 0.114 * b < 128 else light))   # same rule as Theme.isDark
PY
cp -R "$ENGINE/zig-out/share/terminfo" "$APP/Contents/Resources/terminfo"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.doldoldol21.pipden</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleName</key><string>pipden</string>
  <key>CFBundleExecutable</key><string>pipden</string>
  <key>CFBundleIconFile</key><string>pipden</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <!-- Permissions of programs run in a tab are judged as this app's. Without a description macOS blocks them without asking (the microphone just gives silence, 2026-12-15). -->
  <key>NSMicrophoneUsageDescription</key><string>A program running in a pipden tab wants to use the microphone.</string>
  <key>NSAudioCaptureUsageDescription</key><string>A program running in a pipden tab wants to use system audio.</string>
  <key>NSCameraUsageDescription</key><string>A program running in a pipden tab wants to use the camera.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>A program running in a pipden tab wants to use your calendars.</string>
  <key>NSCalendarsUsageDescription</key><string>A program running in a pipden tab wants to use your calendars.</string>
  <key>NSCalendarsWriteOnlyAccessUsageDescription</key><string>A program running in a pipden tab wants to use your calendars.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>A program running in a pipden tab wants to use your reminders.</string>
  <key>NSRemindersUsageDescription</key><string>A program running in a pipden tab wants to use your reminders.</string>
  <key>NSAppleEventsUsageDescription</key><string>A program running in a pipden tab wants to use other apps.</string>
  <key>NSContactsUsageDescription</key><string>A program running in a pipden tab wants to use your contacts.</string>
  <key>NSPhotoLibraryUsageDescription</key><string>A program running in a pipden tab wants to use your photos.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>A program running in a pipden tab wants to use speech recognition.</string>
  <key>NSLocationUsageDescription</key><string>A program running in a pipden tab wants to use your location.</string>
  <key>NSLocalNetworkUsageDescription</key><string>A program running in a pipden tab wants to use the local network.</string>
  <key>NSBluetoothAlwaysUsageDescription</key><string>A program running in a pipden tab wants to use Bluetooth.</string>
  <key>NSDesktopFolderUsageDescription</key><string>A program running in a pipden tab wants to use the Desktop folder.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>A program running in a pipden tab wants to use the Documents folder.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>A program running in a pipden tab wants to use the Downloads folder.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>A program running in a pipden tab wants to use external disks.</string>
  <key>NSNetworkVolumesUsageDescription</key><string>A program running in a pipden tab wants to use network disks.</string>
  <key>NSFileProviderDomainUsageDescription</key><string>A program running in a pipden tab wants to use cloud files.</string>
  <key>NSAppBundlesUsageDescription</key><string>A program running in a pipden tab wants to use app management.</string>
  <key>NSAppDataUsageDescription</key><string>A program running in a pipden tab wants to use other apps' data.</string>
  <key>NSSystemAdministrationUsageDescription</key><string>A program running in a pipden tab wants to use system administration.</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
# Debug symbols carry the full path of every source file, with the account name of whoever built it.
strip -S "$APP/Contents/MacOS/pipden" "$APP/Contents/Helpers/pipden"
plutil -replace CFBundleShortVersionString -string "$(tr -d ' \n' <VERSION)" "$APP/Contents/Info.plist"
# Only copies marked "release" update themselves (Sources/pipden/App/Release.swift).
plutil -insert PipdenBuild -string "${PIPDEN_RELEASE:+release}" "$APP/Contents/Info.plist"
# Each build needs its own number, or macOS keeps the old icon.
plutil -replace CFBundleVersion -string "$(date +%Y%m%d%H%M)" "$APP/Contents/Info.plist"
./scripts/sign.sh "$APP"
echo "$PWD/$APP"
