#!/bin/sh
set -eu

: "${RUNS:?Set RUNS to the per-target fuzz iteration limit.}"
script_dir=$(dirname "$0")
cd "$script_dir/.."
crypto=${CRYPTO:-openssl}
optimize=${OPTIMIZE:-safe}
output_dir=${FUZZ_OUTPUT_DIR:-zig-out/fuzz}
cache_dir="$output_dir/cache"
log="$output_dir/fuzz.log"
mkdir -p "$cache_dir/f"
# A previous crash must not fail an otherwise clean run. The current run's
# reproducer remains available for CI upload when the gate fails.
rm -f -- "$cache_dir/f/crash" "$log"

status=0
../../zig build test \
    -Dcrypto="$crypto" \
    -Dfuzz=true \
    -Doptimize="$optimize" \
    --fuzz="$RUNS" \
    --summary all \
    --cache-dir "$cache_dir" > "$log" 2>&1 || status=$?
cat "$log"
if [ "$status" -ne 0 ]; then
    exit "$status"
fi

# Zig 0.17's Maker/Fuzz.zig reports a mutation crash but returns success. Treat
# its diagnostics and crash artifact as failures even when the child exited 0.
if grep -E 'error: test|input saved to|TESTS FAILED|exited with code [1-9]' "$log" >/dev/null; then
    echo "fuzz gate found a test failure despite zig's zero exit status" >&2
    exit 1
fi
if [ -f "$cache_dir/f/crash" ]; then
    echo "fuzz gate found a crash reproducer: $cache_dir/f/crash" >&2
    exit 1
fi
