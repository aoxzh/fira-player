#!/bin/sh
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Reproducible P95 latency telemetry benchmark wrapper (POSIX shell).
# Measures:
#   1. Large-library first-screen query (default 2,048 synthetic items in temp SQLite)
#   2. Playback startup (`resolve_playback` + loopback proxy first-byte latency)
#   3. Seek recovery (cross-chunk Range 206 seeks over loopback proxy)
#
# Usage:
#   sh tools/bench-p95.sh [--release] [--items 2048] [--iterations 30] \
#     [--json-out p95-telemetry.json] [--markdown-out p95-summary.md] \
#     [--budget-first-screen-ms 250] [--budget-startup-ms 150] [--budget-seek-ms 100]

set -eu

PROFILE_FLAG=""
ITEMS="${FIRA_BENCH_ITEMS:-2048}"
ITERATIONS="${FIRA_BENCH_ITERATIONS:-30}"
JSON_OUT=""
MARKDOWN_OUT=""
BUDGET_FIRST_SCREEN=""
BUDGET_STARTUP=""
BUDGET_SEEK=""

while [ $# -gt 0 ]; do
    case "$1" in
        --release)
            PROFILE_FLAG="--release"
            shift
            ;;
        --items)
            ITEMS="$2"
            shift 2
            ;;
        --iterations)
            ITERATIONS="$2"
            shift 2
            ;;
        --json-out)
            JSON_OUT="$2"
            shift 2
            ;;
        --markdown-out)
            MARKDOWN_OUT="$2"
            shift 2
            ;;
        --budget-first-screen-ms)
            BUDGET_FIRST_SCREEN="$2"
            shift 2
            ;;
        --budget-startup-ms)
            BUDGET_STARTUP="$2"
            shift 2
            ;;
        --budget-seek-ms)
            BUDGET_SEEK="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: sh tools/bench-p95.sh [--release] [--items N] [--iterations N] [--json-out PATH] [--markdown-out PATH] [--budget-first-screen-ms MS] [--budget-startup-ms MS] [--budget-seek-ms MS]"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 2
            ;;
    esac
done

if [ -z "$MARKDOWN_OUT" ] && [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    MARKDOWN_OUT="$GITHUB_STEP_SUMMARY"
fi

set -- cargo run --manifest-path core/Cargo.toml -p fira-core --example bench_p95
if [ -n "$PROFILE_FLAG" ]; then
    set -- "$@" "$PROFILE_FLAG"
fi
set -- "$@" -- --items "$ITEMS" --iterations "$ITERATIONS"

if [ -n "$JSON_OUT" ]; then
    set -- "$@" --json-out "$JSON_OUT"
fi
if [ -n "$MARKDOWN_OUT" ]; then
    set -- "$@" --markdown-out "$MARKDOWN_OUT"
fi
if [ -n "$BUDGET_FIRST_SCREEN" ]; then
    set -- "$@" --budget-first-screen-ms "$BUDGET_FIRST_SCREEN"
fi
if [ -n "$BUDGET_STARTUP" ]; then
    set -- "$@" --budget-startup-ms "$BUDGET_STARTUP"
fi
if [ -n "$BUDGET_SEEK" ]; then
    set -- "$@" --budget-seek-ms "$BUDGET_SEEK"
fi

exec "$@"
