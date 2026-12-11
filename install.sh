#!/bin/bash
# Builds KnockOpen.app and puts it in the Applications folder of your home folder.
# Run on the Mac:  bash ~/Downloads/KnockOpen/install.sh
set -euo pipefail
cd "$(dirname "$0")"

if [ "$(uname -s)" != "Darwin" ]; then
    echo "Run this on the MacBook, not on this computer."
    exit 1
fi
if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" != "1" ]; then
    echo "KnockOpen needs a MacBook with an Apple chip."
    exit 1
fi
if ! xcode-select -p >/dev/null 2>&1; then
    echo "Apple's free developer tools are needed to build the app."
    echo "Click Install in the window that opens, wait for it to finish, then run this again."
    xcode-select --install || true
    exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/KnockOpen.app"
binary="$app/Contents/MacOS/KnockOpen"
mkdir -p "$app/Contents/MacOS"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.knockopen.app</string>
    <key>CFBundleName</key><string>KnockOpen</string>
    <key>CFBundleExecutable</key><string>KnockOpen</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.1</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

echo "Building KnockOpen..."
if ! xcrun swiftc -swift-version 5 -O -suppress-warnings -parse-as-library \
    -target arm64-apple-macos14.0 -o "$binary" ./*.swift > "$work/build.log" 2>&1; then
    cat "$work/build.log"
    echo
    echo "The build failed. Copy everything above and send it to Claude."
    exit 1
fi
codesign --force --sign - "$app"

echo "Checking knock detection and shortcuts..."
if ! "$binary" --selftest; then
    echo
    echo "A check failed. Copy everything above and send it to Claude."
    exit 1
fi

echo "Checking the motion sensor (5 seconds)..."
if ! "$binary" --probe; then
    echo "  Installing anyway. The settings window shows the sensor's status."
fi

destination="$HOME/Applications/KnockOpen.app"
mkdir -p "$HOME/Applications"
pkill -x KnockOpen 2>/dev/null || true
sleep 1
rm -rf "$destination"
ditto "$app" "$destination"
open "$destination"

echo
echo "Done. KnockOpen is in $destination"
echo "Look for the hand icon in the menu bar. Open the app again to see its settings."
