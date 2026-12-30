#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT="$PWD"; TEMP="$(mktemp -d)"; trap 'rm -rf "$TEMP"' EXIT
APP="$TEMP/Probe.app/Contents"
mkdir -p "$APP/MacOS" "$APP/Resources"
cp -R "$ROOT/RoweApp/RoweShared/Icons/Assets/RoweIconSe.bundle" "$APP/Resources/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Probe</string><key>CFBundleIdentifier</key><string>me.traverses.rowe.iconse-probe</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
PLIST
xcrun --sdk macosx swiftc -swift-version 6 -O -parse-as-library "$ROOT/RoweApp/RoweShared/Icons/RoweIconSe.swift" "$ROOT/bench/iconse-native/Probe.swift" -framework SwiftUI -framework Compression -framework CoreGraphics -framework AppKit -o "$APP/MacOS/Probe"
"$APP/MacOS/Probe"
