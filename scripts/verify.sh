#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

expect_unsupported() {
    lane=$1
    module=$2
    if output=$(./zig build "$lane" "-Dmodule=$module" 2>&1); then
        printf 'verify: %s unexpectedly accepted %s\n' "$lane" "$module" >&2
        return 1
    fi
    if ! printf '%s\n' "$output" | rg -Fq "$lane: no compatible work for $module"; then
        printf '%s\n' "$output" >&2
        return 1
    fi
    printf 'verify: %s rejected %s\n' "$lane" "$module"
}

expect_unsupported test-component http
expect_unsupported fuzz ziglint

lanes="check test-unit test-component test-integration test-e2e lint lint-proof docs graph export-check offline-check"
for lane in $lanes; do
    echo "== verify: ./zig build $lane =="
    ./zig build "$lane" --summary all
done

echo "== verify: all required lanes ran =="
