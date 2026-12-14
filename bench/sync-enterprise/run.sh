#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BENCH_DIR="$ROOT_DIR/bench/sync-enterprise"
REPEATS="${WISH_REPEATS:-3}"

TMP_BIN="$(mktemp /tmp/rowe-server-bench.XXXXXX)"
trap 'rm -f "$TMP_BIN"' EXIT

(cd "$ROOT_DIR/RoweServer" && go build -o "$TMP_BIN" ./cmd/server)

# Run Go test suite with race detector (equivalence check)
if ! (cd "$ROOT_DIR/RoweServer" && go test -race ./... >/dev/null); then
    echo "metric=0ms wire=0B invariants=0/10 equivalence=FAIL"
    echo "ERROR: RoweServer go test -race failed" >&2
    exit 1
fi

# Run RoweCore Swift test suite (equivalence check)
if ! (cd "$ROOT_DIR/RoweApp/RoweCore" && swift test >/dev/null 2>&1); then
    echo "metric=0ms wire=0B invariants=0/10 equivalence=FAIL"
    echo "ERROR: RoweCore swift test failed" >&2
    exit 1
fi

go run "$BENCH_DIR/harness.go" \
    --bin "$TMP_BIN" \
    --baseline "$BENCH_DIR/baseline.sha256" \
    --repeats "$REPEATS"
