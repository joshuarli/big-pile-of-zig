#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
repo=$PWD

die() {
    printf 'check-sharded-record: %s\n' "$*" >&2
    exit 1
}

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    printf 'usage: %s SHARD-RESULTS-DIR [EXPECTED-REVISION]\n' "$0" >&2
    exit 2
fi
root=$1
expected_revision=${2:-${EXPECTED_REVISION:-}}
if [ -z "$expected_revision" ]; then
    printf 'usage: %s SHARD-RESULTS-DIR EXPECTED-REVISION\n' "$0" >&2
    printf 'or set EXPECTED_REVISION\n' "$0" >&2
    exit 2
fi
[ -d "$root" ] || die "missing shard results directory: $root"
command -v jaq >/dev/null 2>&1 || die 'missing required tool: jaq'

expected_target_prefix=
case "${QUALIFICATION_ARCH:-}" in
    '') ;;
    amd64) expected_target_prefix=x86_64 ;;
    arm64) expected_target_prefix=aarch64 ;;
    *) die "unknown QUALIFICATION_ARCH: $QUALIFICATION_ARCH" ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/bpoz-sharded-record.XXXXXX") || die 'cannot create scratch directory'
cleanup() {
    status=$?
    trap - EXIT INT TERM HUP QUIT
    rm -rf "$tmp" || :
    exit "$status"
}
signal_cleanup() {
    signal=$1
    printf 'check-sharded-record: interrupted by %s\n' "$signal" >&2
    trap - EXIT INT TERM HUP QUIT
    rm -rf "$tmp" || :
    trap - "$signal"
    kill -s "$signal" "$$"
}
trap cleanup EXIT
trap 'signal_cleanup INT' INT
trap 'signal_cleanup TERM' TERM
trap 'signal_cleanup HUP' HUP
trap 'signal_cleanup QUIT' QUIT
profiles="$tmp/profiles"
: > "$profiles"

shard_count=0
for results in "$root"/*/results.json; do
    [ -e "$results" ] || die "no shard results found under $root"
    shard_count=$((shard_count + 1))
    shard_dir=$(dirname "$results")
    shard_name=$(basename "$shard_dir")
    sh tests/gates/linux/check-record.sh "$shard_dir" "$expected_revision" >/dev/null
    execution=$(jaq -r '.execution' "$results")
    [ "$execution" = native ] || die "$shard_name: expected native execution, got $execution"
    target=$(jaq -r '.target' "$results")
    if [ -n "$expected_target_prefix" ]; then
        case "$target" in
            "$expected_target_prefix"-linux*) ;;
            *) die "$shard_name: target is $target, expected $expected_target_prefix-linux for $QUALIFICATION_ARCH" ;;
        esac
    fi
    not_passed=$(jaq -r '[.profiles[] | select(.status != "pass") | .profile] | join(",")' "$results")
    [ -z "$not_passed" ] || die "$shard_name: profiles did not pass: $not_passed"
    jaq -r '.profiles[].profile' "$results" >> "$profiles"
done
[ "$shard_count" -gt 0 ] || die 'no shards found'

LC_ALL=C sort "$profiles" > "$tmp/profiles.sorted" || die 'could not sort shard profiles'
duplicates=$(uniq -d "$tmp/profiles.sorted") || die 'could not find duplicate shard profiles'
[ -z "$duplicates" ] || die "profiles appear in more than one shard: $duplicates"
printf '%s\n' isolation M0 M1 M2 M3 M4 offline-checkout offline-relocated tests-compress tests-system tests-network > "$tmp/expected-profiles.raw"
LC_ALL=C sort -u "$tmp/expected-profiles.raw" > "$tmp/expected-profiles" || die 'could not sort expected profiles'
LC_ALL=C sort -u "$profiles" > "$tmp/actual-profiles" || die 'could not sort actual profiles'
if ! diff -u "$tmp/expected-profiles" "$tmp/actual-profiles"; then
    die 'sharded profiles do not match the required profile set'
fi

count_success_step() {
    wanted=$1
    total=0
    for log in "$root"/*/logs/tests-*.log; do
        [ -e "$log" ] || continue
        count=$(awk -v step="$wanted" '$1 == step && $2 == "success" { count += 1 } END { print count + 0 }' "$log")
        total=$((total + count))
    done
    printf '%s\n' "$total"
}

registry="$repo/tests/xsh-contract/registry.tsv"
awk -F '\t' '$6 == "behavior" && $7 == "required" && $3 != "-" { print $3 }' "$registry" > "$tmp/modules.raw" || die 'could not read the qualification registry'
LC_ALL=C sort -u "$tmp/modules.raw" > "$tmp/modules" || die 'could not sort the required module set'
printf '%s\n' stdx >> "$tmp/modules"
: > "$tmp/expected-unit-steps.raw"
while IFS= read -r module; do
    [ -n "$module" ] || continue
    count=$(count_success_step "test-unit-$module")
    [ "$count" = 1 ] || die "test-unit-$module succeeded $count times across the shards, expected exactly once"
    printf 'test-unit-%s\n' "$module" >> "$tmp/expected-unit-steps.raw"
done < "$tmp/modules"
LC_ALL=C sort -u "$tmp/expected-unit-steps.raw" > "$tmp/expected-unit-steps"
: > "$tmp/actual-unit-steps"
for log in "$root"/*/logs/tests-*.log; do
    [ -e "$log" ] || continue
    awk '$1 ~ /^test-unit-/ && $2 == "success" { print $1 }' "$log" >> "$tmp/actual-unit-steps"
done
LC_ALL=C sort -u "$tmp/actual-unit-steps" > "$tmp/actual-unit-steps.sorted"
if ! diff -u "$tmp/expected-unit-steps" "$tmp/actual-unit-steps.sorted"; then
    die 'executed unit test steps do not match the required module set'
fi
printf '%s\n' test-component test-xsh-contract fuzz-http > "$tmp/expected-fixed-steps.raw"
LC_ALL=C sort -u "$tmp/expected-fixed-steps.raw" > "$tmp/expected-fixed-steps" || die 'could not sort expected fixed steps'
: > "$tmp/actual-fixed-steps"
for step in test-component test-xsh-contract fuzz-http; do
    count=$(count_success_step "$step")
    [ "$count" = 1 ] || die "$step succeeded $count times across the shards, expected exactly once"
done
for log in "$root"/*/logs/tests-*.log; do
    [ -e "$log" ] || continue
    awk '$2 == "success" && ($1 == "test-component" || $1 == "test-xsh-contract" || $1 == "fuzz-http") { print $1 }' "$log" >> "$tmp/actual-fixed-steps"
done
LC_ALL=C sort -u "$tmp/actual-fixed-steps" > "$tmp/actual-fixed-steps.sorted"
if ! diff -u "$tmp/expected-fixed-steps" "$tmp/actual-fixed-steps.sorted"; then
    die 'executed fixed test steps do not match the required set'
fi

printf 'check-sharded-record: %s shards passed with every required profile and test lane exactly once\n' "$shard_count"
