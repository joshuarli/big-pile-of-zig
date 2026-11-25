#!/bin/sh
# Required offline campaign: every lane must run; any failure stops the run.
set -eu
cd "$(dirname "$0")/.."

lanes="check test-unit test-component test-integration test-e2e lint lint-proof docs graph export-check offline-check"
for lane in $lanes; do
    echo "== verify: ./zig build $lane =="
    ./zig build "$lane"
done

echo "== verify: all required lanes ran =="
