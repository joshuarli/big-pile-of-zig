#!/bin/sh
# Qualify the versioned ReleaseSafe verification binaries on pinned Buildlib.
set -eu

fail() { echo "zxsh-buildlib: $*" >&2; exit 1; }

[ "$#" -eq 3 ] || fail 'usage: zxsh-buildlib-gate.sh BUILDLIB_REPO ZXSH ZXSHT'
repo=$(realpath "$1")
candidate=$(realpath "$2")
runner=$(realpath "$3")
revision=27b1edeac487e88a971552f7f458ea6c3d38c63a
rust=b29303014216eda9e3ec3625f37d1b89d9003c34
source=$(git rev-parse HEAD)
[ -x "$candidate" ] && [ -x "$runner" ] || fail 'missing executable candidate pair'
[ "$(git -C "$repo" rev-parse HEAD)" = "$revision" ] || fail "Buildlib must be at $revision"
[ -z "$(git -C "$repo" status --porcelain --untracked-files=all)" ] || fail 'Buildlib checkout must be clean'
case $("$candidate" --version) in
    xsh*" ($source)") ;;
    *) fail "expected candidate version $source" ;;
esac

root=$(pwd -P)
mkdir -p "$root/.work/tmp"
tmp=$(mktemp -d "$root/.work/tmp/zxsh-buildlib.XXXXXXXX")
echo "Buildlib evidence: $tmp"
sha256sum "$candidate" "$runner" "$(dirname "$runner")/xsh-test-helper" >"$tmp/binaries.sha256"
printf '%s\n' "$revision" >"$tmp/revision"
(
    cd "$repo"
    sh bootstrap/xsh-products "$tmp/rust.json" >"$tmp/rust.env"
)
jaq -e --arg revision "$rust" \
    '.source == $revision and .build == "release" and .linkage == "static" and .target == "x86_64-unknown-linux-musl"' \
    "$tmp/rust.json" >/dev/null || fail "expected the Buildlib-pinned static Rust products at $rust"
# The pinned Buildlib bootstrap emits the two authenticated local paths.
. "$tmp/rust.env"
status=0
TMPDIR="$tmp" "$XSH" "$repo/scripts/compare_zxsh.xsh" -- "$XSH" "$XSHT" "$candidate" "$runner" \
    >"$tmp/comparison.log" 2>&1 || status=$?
printf '%s\n' "$status" >"$tmp/status"
cat "$tmp/comparison.log"
# Buildlib 27b1edea intentionally rejects stale exceptions for its old experimental
# version. For this candidate the whole original exception list must be stale,
# with 579/579 tests and 10/10 commands matching. Never edit their list or sources.
summary="Buildlib $revision: 579 of 579 native test cases and 10 of 10 commands match."
awk -F '\t' '/^[[:space:]]*$/ || /^#/ { next }
    { print "GONE: " $1 " now matches; remove it from scripts/zxsh-differences.txt" }' \
    "$repo/scripts/zxsh-differences.txt" >"$tmp/expected-stale"
expected_status=0
[ ! -s "$tmp/expected-stale" ] || expected_status=1
{
    printf '%s\n' "$summary"
    cat "$tmp/expected-stale"
} | LC_ALL=C sort >"$tmp/expected-report"
LC_ALL=C sort "$tmp/comparison.log" >"$tmp/observed-report"
[ "$status" -eq "$expected_status" ] && cmp -s "$tmp/expected-report" "$tmp/observed-report" ||
    fail 'incomplete, unexpected, or nonmatching comparison'
printf '%s\n' "$summary"
