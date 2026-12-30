#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
core="$PWD/build/core"
resources="$PWD/build/Rowe.app/Contents/Resources/RoweIconSe.bundle"
if [[ ! -f "$core/RoweCore.swiftmodule" || ! -f "$resources/catalog.json" ]]; then
    echo "Build the current macOS release candidate with ./install.sh --build-only first." >&2
    exit 2
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
testapp="$tmp/MenuFixture.app/Contents"
mkdir -p "$testapp/MacOS" "$testapp/Resources"
# Test the candidate app's actual resources, never a development-only path.
cp -R "$resources" "$testapp/Resources/"
cat > "$testapp/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Rowe Menu Fixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>MenuFixture</string>
<key>CFBundleIdentifier</key><string>dev.rowe.qa.icon-menu</string>
</dict></plist>
PLIST
sdk=$(xcrun --sdk macosx --show-sdk-path)
xcrun --sdk macosx swiftc -parse-as-library -swift-version 6 \
    -sdk "$sdk" -target "$(uname -m)-apple-macosx15.0" \
    -I "$core" -L "$core" -lRoweCore -Xlinker -rpath -Xlinker "$core" \
    RoweShared/Icons/*.swift RoweMacOS/DesignSystem/RoweMacIconLabel.swift \
    Tests/mac_icon_pack_menu_smoke.swift -o "$testapp/MacOS/MenuFixture"
"$testapp/MacOS/MenuFixture"
