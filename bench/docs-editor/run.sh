#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT="/tmp/wish-docs-editor-bench"
REPEATS="${WISH_REPEATS:-5}"
COLD="${WISH_COLD:-0}"

if [[ "$COLD" == "1" ]]; then
    rm -rf "$OUT"
fi
mkdir -p "$OUT/core"

SDK="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx15.0"

CORE_SOURCES=()
while IFS= read -r f; do CORE_SOURCES+=("$f"); done < <(find "$REPO_ROOT/RoweApp/RoweCore/Sources" -name '*.swift' | sort)

REBUILD_CORE=0
if [[ ! -f "$OUT/core/libRoweCore.dylib" ]]; then
    REBUILD_CORE=1
else
    for f in "${CORE_SOURCES[@]}"; do
        if [[ "$f" -nt "$OUT/core/libRoweCore.dylib" ]]; then
            REBUILD_CORE=1
            break
        fi
    done
fi

if [[ "$REBUILD_CORE" == "1" ]]; then
    swiftc -parse-as-library -O -whole-module-optimization -num-threads 8 -swift-version 6 \
        -target "$TARGET" -sdk "$SDK" -module-name RoweCore \
        -emit-module -emit-module-path "$OUT/core/RoweCore.swiftmodule" \
        -emit-library -Xlinker -install_name -Xlinker "@rpath/libRoweCore.dylib" \
        -o "$OUT/core/libRoweCore.dylib" "${CORE_SOURCES[@]}"
fi

EDITOR_SOURCES=(
    "$REPO_ROOT/RoweApp/RoweMacOS/Views/Editor/DocumentEditorView.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/Views/Editor/BlockRowView.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/Views/Editor/RoweBlockTextView.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/Views/Editor/RoweCodeTextView.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/Views/Editor/RightInspectorView.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/Views/Editor/SlashMenuView.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/Views/Editor/StyleGalleryModal.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/Views/ShareExport/SharePopoverView.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/Views/Sidebar/DocumentSidebarView.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/Views/CalendarAndTasks/TaskCheckboxControl.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/DesignSystem/ThemeTokens.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/DesignSystem/GlassComponents.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/DesignSystem/CraftCoverArtwork.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/DesignSystem/WashiSeparatorView.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/Services/HapticsManager.swift"
    "$REPO_ROOT/RoweApp/RoweMacOS/Services/SoundManager.swift"
)
while IFS= read -r f; do EDITOR_SOURCES+=("$f"); done < <(find "$REPO_ROOT/RoweApp/RoweShared" -name '*.swift' | sort)

swiftc -parse-as-library -O -whole-module-optimization -num-threads 8 -swift-version 6 \
    -target "$TARGET" -sdk "$SDK" -module-name RoweDocsBench \
    -I "$OUT/core" -L "$OUT/core" -lRoweCore \
    -framework SwiftUI -framework AppKit -framework Metal -framework MetalKit \
    -framework QuartzCore -framework UniformTypeIdentifiers -framework AVFoundation \
    -framework CoreImage -framework Photos \
    -Xlinker -rpath -Xlinker "$OUT/core" \
    -o "$OUT/harness" "${EDITOR_SOURCES[@]}" "$SCRIPT_DIR/harness.swift"

# 1 warmup + REPEATS timed runs
"$OUT/harness" --timed >/dev/null

TOTALS=()
SWEEPS=()
MAXSTEPS=()
JUMPS=()
for _ in $(seq 1 "$REPEATS"); do
    LINE="$("$OUT/harness" --timed)"
    TOTALS+=("$(echo "$LINE" | sed -E 's/.*total_ms=([0-9.]+).*/\1/')")
    SWEEPS+=("$(echo "$LINE" | sed -E 's/.*sweep_ms=([0-9.]+).*/\1/')")
    MAXSTEPS+=("$(echo "$LINE" | sed -E 's/.*max_step_ms=([0-9.]+).*/\1/')")
    JUMPS+=("$(echo "$LINE" | sed -E 's/.*height_jump_pt=([0-9.]+).*/\1/')")
done

STATS="$(python3 - <<PY
totals = sorted([float(x) for x in "${TOTALS[*]}".split()])
sweeps = sorted([float(x) for x in "${SWEEPS[*]}".split()])
maxsteps = sorted([float(x) for x in "${MAXSTEPS[*]}".split()])
jumps = sorted([float(x) for x in "${JUMPS[*]}".split()])
mid = len(totals) // 2
print(f"{totals[mid]:.1f} {totals[0]:.1f} {totals[-1]:.1f} {sweeps[mid]:.1f} {maxsteps[mid]:.1f} {jumps[mid]:.0f}")
PY
)"
read -r MED_TOTAL MIN_TOTAL MAX_TOTAL MED_SWEEP MED_MAXSTEP MED_JUMP <<< "$STATS"

CHECK_OUT="$("$OUT/harness" --check "$REPO_ROOT")"
ACTUAL_SHA="$(echo "$CHECK_OUT" | sed -E 's/.*sha256=([a-f0-9]+).*/\1/')"
INV_STR="$(echo "$CHECK_OUT" | sed -E 's/.*invariants=([0-9]+\/[0-9]+).*/\1/')"

# Run RoweCore unit tests & iOS syntax check
CORE_TEST_OK=1
(cd "$REPO_ROOT/RoweApp/RoweCore" && swift test >/dev/null 2>&1) || CORE_TEST_OK=0

IOS_PARSE_OK=1
xcrun swiftc -parse "$REPO_ROOT/RoweApp/RoweIOS/Views/Editor/IOSDocumentEditorView.swift" "$REPO_ROOT/RoweApp/RoweIOS/DesignSystem/IOSTheme.swift" >/dev/null 2>&1 || IOS_PARSE_OK=0

EQ="PASS"
if [[ "$CORE_TEST_OK" != "1" || "$IOS_PARSE_OK" != "1" ]]; then
    EQ="FAIL"
fi

if [[ "${WISH_CAPTURE_BASELINE:-0}" == "1" ]]; then
    echo "$ACTUAL_SHA" > "$SCRIPT_DIR/baseline.sha256"
fi

if [[ -f "$SCRIPT_DIR/baseline.sha256" ]]; then
    EXPECTED_SHA="$(cat "$SCRIPT_DIR/baseline.sha256" | tr -d '[:space:]')"
    if [[ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]]; then
        EQ="FAIL"
    fi
else
    EQ="FAIL"
fi

echo "metric=${MED_TOTAL}ms spread=${MIN_TOTAL}-${MAX_TOTAL}ms sweep=${MED_SWEEP}ms maxStep=${MED_MAXSTEP}ms heightJump=${MED_JUMP}pt invariants=${INV_STR} equivalence=${EQ}"

if [[ "$EQ" != "PASS" ]]; then
    exit 1
fi
