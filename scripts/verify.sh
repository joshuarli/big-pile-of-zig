#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

lanes="check test-unit test-component test-integration test-e2e lint lint-proof docs graph export-check offline-check"
for lane in $lanes; do
    echo "== verify: ./zig build $lane =="
    ./zig build "$lane"
done

echo "== verify: all required lanes ran =="
