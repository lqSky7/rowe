#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
core="$PWD/build/core"
resources="$PWD/build/Rowe.app/Contents/Resources/RoweIconSe.bundle"
if [[ ! -f "$core/RoweCore.swiftmodule" || ! -f "$resources/catalog.json" ]]; then
    echo "Build the candidate with ./install.sh --build-only before this check." >&2
    exit 2
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
contents="$tmp/TabFixture.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp -R "$resources" "$contents/Resources/"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleExecutable</key><string>TabFixture</string><key>CFBundleIdentifier</key><string>dev.rowe.qa.icon-interactions</string></dict></plist>
PLIST
sources=()
while IFS= read -r source; do sources+=("$source"); done < <(find RoweMacOS RoweShared -name '*.swift' ! -name RoweApp.swift | sort)
xcrun --sdk macosx swiftc -parse-as-library -swift-version 6 -Onone -whole-module-optimization -num-threads 4 \
    -sdk "${ROWE_SDK:-$(xcrun --sdk macosx --show-sdk-path)}" -target "$(uname -m)-apple-macosx15.0" \
    -I "$core" -L "$core" -lRoweCore -Xlinker -rpath -Xlinker "$core" \
    "${sources[@]}" Tests/mac_icon_interaction_smoke.swift -o "$contents/MacOS/TabFixture"
"$contents/MacOS/TabFixture"
