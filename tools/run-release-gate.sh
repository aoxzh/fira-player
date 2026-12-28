#!/bin/sh
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Cross-Module Release Gate runner (POSIX shell).
# Executes the end-to-end scenario test suites and P95 telemetry benchmark
# required before merging to main or cutting a release:
#   1. Dual temporary SQLite DB scenarios (sync-then-scan, collection rename vs
#      delete tombstones, multi-profile progress isolation) across fira-library,
#      fira-sync, fira-core, and fira-node.
#   2. 201-movie pagination & cross-page filter/sort stability (fira-library & fira-core).
#   3. Loopback HTTP media server scenarios (Jellyfin/Emby HLS first segment,
#      short 206 Range continuation, 720p quality re-negotiation, extensionless
#      HLS sub-playlists, >8192-segment VOD playlists, VFS Range proxy).
#   4. P95 performance telemetry (2,048+ item first-screen, playback startup,
#      and seek recovery) with optional JSON/Markdown artifact export.
#   5. Optional Flutter analyze + test (--with-flutter).

set -eu

WITH_FLUTTER=0
RELEASE_BENCH=0
JSON_OUT=""
MARKDOWN_OUT=""
ITEMS="${FIRA_BENCH_ITEMS:-2048}"
ITERATIONS="${FIRA_BENCH_ITERATIONS:-25}"
BUDGET_FIRST_SCREEN="${FIRA_P95_BUDGET_FIRST_SCREEN_MS:-600}"
BUDGET_STARTUP="${FIRA_P95_BUDGET_STARTUP_MS:-400}"
BUDGET_SEEK="${FIRA_P95_BUDGET_SEEK_MS:-300}"

while [ $# -gt 0 ]; do
    case "$1" in
        --with-flutter)
            WITH_FLUTTER=1
            shift
            ;;
        --release-bench)
            RELEASE_BENCH=1
            shift
            ;;
        --json-out)
            JSON_OUT="$2"
            shift 2
            ;;
        --markdown-out)
            MARKDOWN_OUT="$2"
            shift 2
            ;;
        --items)
            ITEMS="$2"
            shift 2
            ;;
        --iterations)
            ITERATIONS="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: sh tools/run-release-gate.sh [--with-flutter] [--release-bench] [--json-out PATH] [--markdown-out PATH] [--items N] [--iterations N]"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 2
            ;;
    esac
done

echo "==> [1/4] Rust library, sync, scanner & VFS scenario tests (dual-DB, profiles, 201-movie pagination)"
cargo test --manifest-path core/Cargo.toml -p fira-library -p fira-sync -p fira-scanner -p fira-vfs

echo "==> [2/4] Rust core & loopback media server scenario tests (HLS, Range 206, renegotiation, release gate)"
cargo test --manifest-path core/Cargo.toml -p fira-core --lib
cargo test --manifest-path core/Cargo.toml -p fira-core --test stream_proxy_e2e
cargo test --manifest-path core/Cargo.toml -p fira-core --test p95_perf_and_release_gate -- --nocapture

echo "==> [3/4] fira-node SyncHub & HTTP integration tests"
cargo test --manifest-path core/bins/fira-node/Cargo.toml

echo "==> [4/4] P95 latency telemetry benchmark (${ITEMS} items, ${ITERATIONS} iterations)"
set -- sh tools/bench-p95.sh --items "$ITEMS" --iterations "$ITERATIONS" \
    --budget-first-screen-ms "$BUDGET_FIRST_SCREEN" \
    --budget-startup-ms "$BUDGET_STARTUP" \
    --budget-seek-ms "$BUDGET_SEEK"
if [ "$RELEASE_BENCH" -eq 1 ]; then
    set -- "$@" --release
fi
if [ -n "$JSON_OUT" ]; then
    set -- "$@" --json-out "$JSON_OUT"
fi
if [ -n "$MARKDOWN_OUT" ]; then
    set -- "$@" --markdown-out "$MARKDOWN_OUT"
fi
"$@"

if [ "$WITH_FLUTTER" -eq 1 ]; then
    echo "==> [Flutter] Analyze & widget/unit test suite"
    (cd app && flutter analyze && flutter test)
fi

echo "PASS: Cross-module release gate & P95 telemetry checks succeeded."
