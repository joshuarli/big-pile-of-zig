#!/bin/sh
set -eu
script_dir=$(dirname "$0")
cd "$script_dir/.."

mkdir -p .work/tmp
work=
lib_fixture=
tool_fixture=
bad_fixture=
cleanup() {
    if [ -n "$work" ]; then rm -rf "$work"; fi
    if [ -n "$lib_fixture" ]; then rm -rf "$lib_fixture"; fi
    if [ -n "$tool_fixture" ]; then rm -rf "$tool_fixture"; fi
    if [ -n "$bad_fixture" ]; then rm -rf "$bad_fixture"; fi
}
interrupt() {
    signal=$1
    trap - EXIT
    cleanup
    printf 'lint-proof: interrupted\n' >&2
    trap - "$signal"
    kill -s "$signal" "$$"
}
trap cleanup EXIT
trap 'interrupt INT' INT
trap 'interrupt TERM' TERM

work=$(mktemp -d .work/tmp/lint-proof.XXXXXX)
lib_fixture=$(mktemp -d libs/aho-corasick/src/lint-proof.XXXXXX)
tool_fixture=$(mktemp -d tools/ziglint/src/lint-proof.XXXXXX)
bad_fixture=$(mktemp -d tests/lint-proof.XXXXXX)

for dir in "$lib_fixture" "$tool_fixture"; do
    printf 'const a = @import("std");\nconst b = @import("std");\n' > "$dir/duplicate.zig"
done
printf 'pub const find = @import("std").mem.indexOf;\n' > "$lib_fixture/deprecated.zig"
printf 'const malformed = ; // ziglint-ignore: Z003\n' > "$bad_fixture/malformed.zig"

log="$work/lint.log"
if ./zig build lint > "$log" 2>&1; then
    echo "lint-proof: root lint accepted the injected violations" >&2
    exit 1
fi

expect_finding() {
    if ! findings=$(rg -F "$1:" "$log") || ! printf '%s\n' "$findings" | rg -Fq "$2:"; then
        printf 'lint-proof: expected %s for %s\n' "$2" "$1" >&2
        cat "$log" >&2
        return 1
    fi
}

expect_finding "src/${lib_fixture##*/}/duplicate.zig" Z007
expect_finding "src/${tool_fixture##*/}/duplicate.zig" Z007
expect_finding "src/${lib_fixture##*/}/deprecated.zig" Z011
expect_finding "$bad_fixture/malformed.zig" Z003
cleanup
trap - EXIT INT TERM
./zig build lint
echo "lint-proof: PASS"
