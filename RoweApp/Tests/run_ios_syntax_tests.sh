#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROWE_APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

IOS_FILES=()
while IFS= read -r f; do
  IOS_FILES+=("$f")
done < <(find "$ROWE_APP_DIR/RoweIOS" -name '*.swift' | sort)

echo "Checking Swift syntax across ${#IOS_FILES[@]} iOS files (no Simulator)..."
xcrun swiftc -parse "${IOS_FILES[@]}"
echo "PASS: All ${#IOS_FILES[@]} iOS Swift files parsed cleanly."
