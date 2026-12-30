#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROWE_APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SDK="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx15.0"

if [[ ! -f "$ROWE_APP_DIR/build/core/RoweCore.swiftmodule" ]]; then
  (cd "$ROWE_APP_DIR" && ./install.sh --build-only)
fi

APP_SOURCES=()
while IFS= read -r f; do
  [[ "$(basename "$f")" == "RoweApp.swift" ]] && continue
  APP_SOURCES+=("$f")
done < <(find "$ROWE_APP_DIR/RoweMacOS" "$ROWE_APP_DIR/RoweShared" -name '*.swift' | sort)

tmp=$(mktemp -d "${TMPDIR:-/tmp}/rowe-editor.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
fixture="$tmp/EditorRegression.app/Contents"
OUT_BIN="$fixture/MacOS/EditorRegression"
/bin/bash "$SCRIPT_DIR/stage_mac_icon_fixture.sh" "$fixture" EditorRegression dev.rowe.qa.editor-regression \
    "$ROWE_APP_DIR/RoweShared/Icons/Assets/RoweIconSe.bundle"
swiftc -parse-as-library -Onone -swift-version 6 -target "$TARGET" -sdk "$SDK" \
  -I "$ROWE_APP_DIR/build/core" \
  -L "$ROWE_APP_DIR/build/Rowe.app/Contents/Frameworks" -lRoweCore \
  -Xlinker -rpath -Xlinker "$ROWE_APP_DIR/build/Rowe.app/Contents/Frameworks" \
  -framework AppKit -framework SwiftUI -framework Metal -framework MetalKit -framework QuartzCore -framework UniformTypeIdentifiers -framework AVFoundation -framework EventKit -framework LocalAuthentication \
  "${APP_SOURCES[@]}" \
  "$SCRIPT_DIR/mac_editor_regression_test.swift" \
  -o "$OUT_BIN"

"$OUT_BIN" "$@"
