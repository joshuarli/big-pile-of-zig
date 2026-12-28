#!/bin/sh
set -eu

gate=$(cd "$(dirname "$0")" && pwd)/allocation-test-debt.sh
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' 0
cd "$scratch"
git init -q
git config user.name 'Allocation gate fixture'
git config user.email 'allocation-gate@example.invalid'
git commit -qm 'empty base' --allow-empty
empty=$(git rev-parse HEAD)
mkdir -p scripts
debt=scripts/allocation-test-debt

expect_success() {
    label=$1
    shift
    if ! output=$("$@" 2>&1); then
        printf 'test-allocation-test-debt: %s unexpectedly failed:\n%s\n' "$label" "$output" >&2
        exit 1
    fi
}

expect_failure() {
    label=$1
    diagnostic=$2
    shift 2
    if output=$("$@" 2>&1); then
        printf 'test-allocation-test-debt: %s unexpectedly passed\n' "$label" >&2
        exit 1
    fi
    if ! printf '%s\n' "$output" | grep -F "$diagnostic" >/dev/null; then
        printf 'test-allocation-test-debt: %s failed for the wrong reason:\n%s\n' "$label" "$output" >&2
        exit 1
    fi
}

commit() {
    git add -A
    git commit -qm "$1"
}

printf '%s\n' libs/old tools/old > "$debt"
commit 'seed baseline'
base=$(git rev-parse HEAD)
expect_success 'first landing' sh "$gate" compare "$empty"
expect_success 'unchanged set' sh "$gate" compare "$base"

printf '%s\n' tools/old libs/old > "$debt"
commit 'reorder entries'
expect_success 'reordered set' sh "$gate" compare "$base"

printf '%s\n' libs/old > "$debt"
commit 'remove old tool'
expect_success 'remove an exception' sh "$gate" compare "$base"
smaller=$(git rev-parse HEAD)

printf '%s\n' libs/old tools/old > "$debt"
commit 'restore removed entry'
expect_failure 'reintroduce removed entry' 'new entries are not allowed' sh "$gate" compare "$smaller"

printf '%s\n' libs/new tools/old > "$debt"
commit 'trade an old one for another'
expect_failure 'equal-count substitution' 'new entries are not allowed' sh "$gate" compare "$base"

printf '%s\n' libs/old libs/old > "$debt"
commit 'duplicate an entry'
expect_failure 'duplicate entry' 'invalid or duplicate entry' sh "$gate" compare "$base"

printf '%s\n' 'libs/old/child' > "$debt"
commit 'use a malformed package path'
expect_failure 'invalid entry' 'invalid or duplicate entry' sh "$gate" compare "$base"

: > "$debt"
commit 'empty debt list'
expect_success 'remove all exceptions' sh "$gate" compare "$base"
cleared=$(git rev-parse HEAD)
expect_failure 'missing baseline revision' 'cannot resolve base' sh "$gate" compare missing-revision

printf '%s\n' libs/old > "$debt"
commit 'reintroduce debt after clearing list'
expect_failure 'empty debt cannot grow' 'new entries are not allowed' sh "$gate" compare "$cleared"

rm "$debt"
commit 'delete the ratchet'
expect_failure 'deleted list' 'does not contain a regular' sh "$gate" compare "$base"

ln -s other "$debt"
commit 'replace the list with a symbolic link'
expect_failure 'symbolic link list' 'does not contain a regular' sh "$gate" compare "$base"
rm "$debt"

# Only compare() runs on docs-only changes. Check scan()'s status handling
# without depending on a host ripgrep installation in this small fixture.
mkdir -p libs/old bin
: > libs/old/build.zig.zon
cat > bin/rg <<'EOF'
#!/bin/sh
case "$*:${SCAN_CASE-}" in
    *std*Allocator*:allocator-error|*checkAllAllocationFailures*:marker-error) exit 2 ;;
    *std*Allocator*:*) exit 0 ;;
    *checkAllAllocationFailures*:marker) exit 0 ;;
    *checkAllAllocationFailures*:*) exit 1 ;;
    *) exit 3 ;;
esac
EOF
chmod +x bin/rg
PATH="$scratch/bin:$PATH"
export PATH
: > "$debt"
expect_failure 'new allocating package missing marker' 'allocates but has no test marker' sh "$gate" scan
expect_failure 'allocator search I/O failure' 'source search failed (2)' env SCAN_CASE=allocator-error sh "$gate" scan
expect_failure 'marker search I/O failure' 'source search failed (2)' env SCAN_CASE=marker-error sh "$gate" scan
expect_success 'new allocating package with marker' env SCAN_CASE=marker sh "$gate" scan
printf '%s\n' libs/old > "$debt"
expect_success 'existing debt exception' sh "$gate" scan
expect_failure 'remove now-tested exception' 'has a test marker; remove it' env SCAN_CASE=marker sh "$gate" scan
printf '%s\n' libs/unknown > "$debt"
expect_failure 'unknown package exception' 'unknown package libs/unknown' sh "$gate" scan

echo 'test-allocation-test-debt: ok'
