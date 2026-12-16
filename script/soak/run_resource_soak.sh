#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SOURCE_FILE="$ROOT_DIR/Sources/Hireva/Services/SoakResourceMetrics.swift"
MAIN_FILE="$ROOT_DIR/script/soak/ResourceMetricsMain.swift"
OUTPUT_DIR="${TMPDIR:-/tmp}/HirevaSoakMetrics"
OUTPUT="$OUTPUT_DIR/resource-metrics-$(date -u +%Y%m%dT%H%M%SZ).csv"
PROCESS_NAME="Hireva"
COLLECTOR_ARGS=()
INTERVAL="5"
DURATION="300"
MAX_BYTES="$((5 * 1024 * 1024))"
MAX_FILES="4"
SOAK_COMMAND=()

usage() {
    cat <<'USAGE'
Usage: bash script/soak/run_resource_soak.sh [options] [-- command [args...]]

Options:
  --output PATH          Metrics CSV path (default: a timestamped file under TMPDIR)
  --process-name NAME    Exact app executable basename (default: Hireva)
  --process-path PATH    Also match the exact absolute path shown by ps -o comm=
  --database PATH        Runtime SQLite path measured read-only
  --trace PATH           Runtime trace base path measured by size only
  --lifecycle-metrics PATH
                         Bounded numeric lifecycle summary
  --interval SECONDS     Sampling interval from 5 through 10 (default: 5)
  --duration SECONDS     Bounded duration up to 86400 (default: 300)
  --max-bytes BYTES      Per-file CSV cap (default: 5242880)
  --max-files COUNT      Active plus rotated file cap (default: 4)
  --helper-name NAME     Additional helper executable basename; may be repeated
  --helper-path PATH     Only count these absolute helper paths, overriding names and ancestry
  --help                 Show this message

Database, trace and lifecycle inputs are disabled unless explicitly provided.
Helpers default to descendants of the matched process. Path options may contain spaces.

The optional command is started for this isolated run. On exit, the runner only
terminates that command wrapper if it is still active; it never kills processes
discovered by name. CSV output contains numeric metrics and timestamps only.
The collector exits nonzero unless exactly one target process meets the required
sample coverage and error limits.
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --output) OUTPUT="$2"; shift 2 ;;
        --process-name) PROCESS_NAME="$2"; shift 2 ;;
        --database)
            SQLITE3_PATH="$(command -v sqlite3 || true)"
            if [[ -z "$SQLITE3_PATH" ]]; then
                echo "error: sqlite3 is required for count-only database metrics" >&2
                exit 1
            fi
            COLLECTOR_ARGS+=(--database "$2" --sqlite3 "$SQLITE3_PATH")
            shift 2 ;;
        --process-path|--helper-path|--helper-name|--trace|--lifecycle-metrics)
            COLLECTOR_ARGS+=("$1" "$2")
            shift 2 ;;
        --interval) INTERVAL="$2"; shift 2 ;;
        --duration) DURATION="$2"; shift 2 ;;
        --max-bytes) MAX_BYTES="$2"; shift 2 ;;
        --max-files) MAX_FILES="$2"; shift 2 ;;
        --help) usage; exit 0 ;;
        --) shift; SOAK_COMMAND=("$@"); break ;;
        *) echo "error: unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/hireva-resource-metrics.XXXXXX")"
COLLECTOR="$BUILD_DIR/resource_metrics"
COMMAND_PID=""
COLLECTOR_PID=""

stop_child() {
    local pid="$1" attempt
    [[ -n "$pid" ]] || return 0
    # Only signal a live job still owned by this shell.
    jobs -p | /usr/bin/grep -Fx "$pid" >/dev/null || return 0
    kill -TERM "$pid" 2>/dev/null || true
    for ((attempt = 0; attempt < 20; attempt++)); do
        if ! kill -0 "$pid" 2>/dev/null; then break; fi
        sleep 0.1
    done
    if kill -0 "$pid" 2>/dev/null; then
        echo "warning: child $pid did not stop after TERM" >&2
        return 1
    fi
    wait "$pid" 2>/dev/null || true
}

cleanup() {
    local status=$?
    trap - EXIT INT TERM
    stop_child "$COLLECTOR_PID" || status=1
    stop_child "$COMMAND_PID" || status=1
    rm -rf "$BUILD_DIR"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

xcrun swiftc -parse-as-library "$SOURCE_FILE" "$MAIN_FILE" -o "$COLLECTOR"

if [[ ${#SOAK_COMMAND[@]} -gt 0 ]]; then
    "${SOAK_COMMAND[@]}" &
    COMMAND_PID=$!
fi

COLLECTOR_ARGS+=(
    --output "$OUTPUT"
    --process-name "$PROCESS_NAME"
    --interval "$INTERVAL"
    --duration "$DURATION"
    --max-bytes "$MAX_BYTES"
    --max-files "$MAX_FILES"
)

# Waiting on a background job lets Bash run INT/TERM traps immediately.
"$COLLECTOR" "${COLLECTOR_ARGS[@]}" &
COLLECTOR_PID=$!
collector_status=0
wait "$COLLECTOR_PID" || collector_status=$?
COLLECTOR_PID=""
exit "$collector_status"
