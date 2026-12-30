#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
core="$PWD/build/core"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/rowe-transitions.XXXXXX")
restore_reduce_motion=
cleanup() {
    local status=$?
    if [[ -n "$restore_reduce_motion" ]]; then
        if ! defaults write com.apple.universalaccess reduceMotion -bool "$restore_reduce_motion"; then
            echo "error: could not restore hosted runner Reduce Motion" >&2
            status=1
        fi
    fi
    rm -rf "$tmp"
    exit "$status"
}
trap cleanup EXIT
# Match install.sh's resource layout, even though this gate runs before the
# final app is packaged. A bare executable silently renders the SF fallback.
fixture="$tmp/TransitionTests.app/Contents"
binary="$fixture/MacOS/TransitionTests"
/bin/bash Tests/stage_mac_icon_fixture.sh "$fixture" TransitionTests dev.rowe.qa.document-transitions \
    "$PWD/RoweShared/Icons/Assets/RoweIconSe.bundle"
sources=()
while IFS= read -r source; do
    sources+=("$source")
done < <(find RoweMacOS RoweShared -name '*.swift' ! -name RoweApp.swift | sort)
swiftc -D ROWE_TRANSITION_TEST -parse-as-library -swift-version 6 -Onone -whole-module-optimization -num-threads 4 \
    -sdk "${ROWE_SDK:-$(xcrun --sdk macosx --show-sdk-path)}" -target "$(uname -m)-apple-macosx15.0" \
    -I "$core" -L "$core" -lRoweCore -Xlinker -rpath -Xlinker "$core" \
    "${sources[@]}" Tests/mac_document_transitions.swift -o "$binary"
ulimit -c 0
# GitHub's hosted macOS image enables Reduce Motion. These tests explicitly
# exercise non-reduced spring frames. Only adjust a disposable hosted VM's
# own preference, preserving it for later steps; never touch self-hosted Macs.
if [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]; then
    prior=$(defaults read com.apple.universalaccess reduceMotion)
    case "$prior" in
        1) restore_reduce_motion=true ;;
        0) restore_reduce_motion=false ;;
        *) echo "error: unexpected hosted runner Reduce Motion preference: $prior" >&2; exit 1 ;;
    esac
    defaults write com.apple.universalaccess reduceMotion -bool false
fi
"$binary" | tee "$tmp/results"
# A skipped scenario must fail even if the test executable exits successfully.
for scenario in 'All Docs open' 'All Docs close' 'Hide document sidebar' 'Show document sidebar' \
                'All Docs scrolling' 'Long editor scrolling' 'Editor resize' 'Idle long editor'; do
    grep -Fq "[PERF] $scenario CPU ms" "$tmp/results" || {
        echo "error: Missing Mac performance measurement $scenario" >&2
        exit 1
    }
done
