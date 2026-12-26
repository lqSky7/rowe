#!/bin/bash
# Host-only. Xcode exports iPhone SDK, compiler flags and module paths that
# must not reach the macOS SwiftPM test process.
set -euo pipefail
cd "$(dirname "$0")/RoweCore"
log=$(mktemp "${TMPDIR:-/tmp}/rowe-performance.XXXXXX")
trap 'rm -f "$log"' EXIT
echo "==> Running Rowe performance budgets"
env -i HOME="$HOME" PATH="/usr/bin:/bin:/usr/sbin:/sbin" \
    DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}" \
    /usr/bin/xcrun --sdk macosx swift test --no-parallel \
    --filter 'InteractionPerformanceTests|PerformanceGateTests|DocumentMotionIdentityTests|WorkspaceRelaunchTests|ScalePerformance10kTasks1kDocsTests|EditorLayoutWorkTests|EditorPerfAndFocusTests|CloudSyncAndStatsPerformanceTests|MascotChoreographyTests|RoweBadgePodiumTests|DocumentStack' \
    2>&1 | tee "$log" || { echo "error: Rowe performance gate failed. See test failures above." >&2; exit 1; }
# SwiftPM can succeed when the test filter no longer selects the benchmarks.
for marker in 'End-of-note typing p95' 'Long note undo redo p95' 'Alternating document tabs p95' 'Checklist completion refresh p95' 'Cached task reads p95' 'Document sidebar toggle' 'Gallery document open' 'Gallery document close' 'Workspace load' 'Atomic save' 'editor viewport updates' 'SearchIndexActor rebuild' 'Gallery burst' 'Base64 probe 100x2MB' 'Formula pathological range' 'Search incremental 20x' 'Idle flush zero-write verified' 'UI contracts' 'Navigation bytes'; do
    grep -Fq "$marker" "$log" || { echo "error: Missing Rowe performance measurement $marker" >&2; exit 1; }
done
