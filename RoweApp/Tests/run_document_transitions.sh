#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
core="$PWD/build/core"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/rowe-transitions.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
sources=()
while IFS= read -r source; do
    sources+=("$source")
done < <(find RoweMacOS RoweShared -name '*.swift' ! -name RoweApp.swift | sort)
swiftc -D ROWE_TRANSITION_TEST -parse-as-library -swift-version 6 -Onone -whole-module-optimization -num-threads 4 \
    -sdk "${ROWE_SDK:-$(xcrun --sdk macosx --show-sdk-path)}" -target "$(uname -m)-apple-macosx15.0" \
    -I "$core" -L "$core" -lRoweCore -Xlinker -rpath -Xlinker "$core" \
    "${sources[@]}" Tests/mac_document_transitions.swift -o "$tmp/TransitionTests"
ulimit -c 0
"$tmp/TransitionTests" | tee "$tmp/results"
# A skipped scenario must fail even if the test executable exits successfully.
for scenario in 'All Docs open' 'All Docs close' 'Hide document sidebar' 'Show document sidebar' \
                'All Docs scrolling' 'Long editor scrolling' 'Editor resize' 'Idle long editor'; do
    grep -Fq "[PERF] $scenario CPU ms" "$tmp/results" || {
        echo "error: Missing Mac performance measurement $scenario" >&2
        exit 1
    }
done
