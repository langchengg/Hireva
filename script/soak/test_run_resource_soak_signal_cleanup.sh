#!/bin/bash
set -euo pipefail

# Use two short-lived copies with identical basenames. The sampler owns only
# the optional command and the collector. The observed target must survive TERM.
runner="$(cd "$(dirname "$0")" && pwd)/run_resource_soak.sh"
root="$(mktemp -d "${TMPDIR:-/tmp}/hireva-soak-test.XXXXXX")"
root="$(cd "$root" && pwd -P)"
target_pid=""
runner_pid=""
cleanup() {
    for pid in "$runner_pid" "$target_pid"; do
        if [[ -n "$pid" ]] && jobs -p | grep -Fx "$pid" >/dev/null; then
            kill -TERM "$pid" 2>/dev/null || true
        fi
    done
    rm -f "$root/Target App" "$root/other/Target App" "$root/metrics.csv"
    rmdir "$root/other" "$root"
}
trap cleanup EXIT
mkdir "$root/other"
printf '%s\n' '#include <unistd.h>' 'int main(void) { sleep(60); return 0; }' | \
    xcrun clang -x c - -o "$root/Target App"
cp "$root/Target App" "$root/other/Target App"
"$root/Target App" &
target_pid=$!
/bin/bash "$runner" --output "$root/metrics.csv" --process-name 'Target App' \
    --process-path "$root/Target App" --duration 30 -- "$root/other/Target App" &
runner_pid=$!
for ((i = 0; i < 200; i++)); do
    if [[ -s "$root/metrics.csv" ]] && grep -F ",$target_pid,1," "$root/metrics.csv" >/dev/null; then
        break
    fi
    kill -0 "$runner_pid"
    sleep 0.1
done
[[ "$i" -lt 200 ]]
children="$(pgrep -P "$runner_pid")"
[[ "$(echo "$children" | wc -l)" -eq 2 ]]
kill -TERM "$runner_pid"
status=0
wait "$runner_pid" || status=$?
runner_pid=""
[[ "$status" -eq 143 ]]
for pid in $children; do
    if kill -0 "$pid" 2>/dev/null; then
        echo "Owned child $pid survived sampler shutdown" >&2
        exit 1
    fi
done
kill -0 "$target_pid"
echo "PASS: exact process path and sampler signal cleanup"
