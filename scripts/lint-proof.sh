#!/bin/sh
# Dogfood wiring proof: inject known violations, require root lint to report
# them, then restore the clean tree.
set -eu
cd "$(dirname "$0")/.."

lib=libs/aho-corasick/src/root.zig
tool=tools/ziglint/src/main.zig
cp "$lib" .work/tmp/lint-proof-lib.zig
cp "$tool" .work/tmp/lint-proof-tool.zig
trap 'cp .work/tmp/lint-proof-lib.zig "$lib"; cp .work/tmp/lint-proof-tool.zig "$tool"' EXIT

printf '\nconst lint_proof_a = @import("std");\nconst lint_proof_b = @import("std");\n' >> "$lib"
printf '\nconst lint_proof_a = @import("std");\nconst lint_proof_b = @import("std");\n' >> "$tool"

if ./zig build lint --verbose > .work/tmp/lint-proof.log 2>&1; then
    echo "lint-proof: root lint did not report the injected violations" >&2
    exit 1
fi
count=$(rg -c 'Z007:' .work/tmp/lint-proof.log || true)
if [ "${count:-0}" -lt 4 ]; then
    echo "lint-proof: expected at least four Z007 findings, got ${count:-0}" >&2
    cat .work/tmp/lint-proof.log >&2
    exit 1
fi
rg -q 'src/root.zig' .work/tmp/lint-proof.log
rg -q 'src/main.zig' .work/tmp/lint-proof.log
echo "lint-proof: PASS"
