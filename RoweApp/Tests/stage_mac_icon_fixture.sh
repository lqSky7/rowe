#!/usr/bin/env bash
# Only fixture launchers call this, before swiftc writes Contents/MacOS/<name>.
# Copy the same native vector bundle as install.sh before measuring or capturing.
set -euo pipefail
contents="$1"; executable="$2"; identifier="$3"; source_bundle="$4"
[[ "$executable" =~ ^[A-Za-z][A-Za-z0-9_-]*$ && "$identifier" =~ ^[A-Za-z0-9.-]+$ ]]
[[ -f "$source_bundle/catalog.json" && -d "$source_bundle/rest" && -d "$source_bundle/motion" ]]
mkdir -p "$contents/MacOS" "$contents/Resources"
cp -R "$source_bundle" "$contents/Resources/"
cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>${executable}</string>
<key>CFBundleIdentifier</key><string>${identifier}</string>
<key>CFBundleName</key><string>${executable}</string>
</dict></plist>
PLIST
