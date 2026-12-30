#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
core="$PWD/build/core"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/rowe-sidebar.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
fixture="$tmp/SidebarGeometry.app/Contents"
binary="$fixture/MacOS/SidebarGeometry"
/bin/bash Tests/stage_mac_icon_fixture.sh "$fixture" SidebarGeometry dev.rowe.qa.sidebar-geometry \
    "$PWD/RoweShared/Icons/Assets/RoweIconSe.bundle"
sources=()
while IFS= read -r source; do
    sources+=("$source")
done < <(find RoweMacOS RoweShared -name '*.swift' ! -name RoweApp.swift | sort)
swiftc -D ROWE_SIDEBAR_GEOMETRY_TEST -parse-as-library -swift-version 6 -Onone -whole-module-optimization -num-threads 4 \
    -sdk "${ROWE_SDK:-$(xcrun --sdk macosx --show-sdk-path)}" -target "$(uname -m)-apple-macosx15.0" \
    -I "$core" -L "$core" -lRoweCore -Xlinker -rpath -Xlinker "$core" \
    "${sources[@]}" Tests/mac_sidebar_geometry.swift -o "$binary"
"$binary"
