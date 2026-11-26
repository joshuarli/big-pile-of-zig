#!/bin/sh
set -eu
script_dir=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
repo=$(CDPATH='' cd -- "$script_dir/../.." && pwd -P)
qualification=$script_dir/qualification.sh
mkdir -p "$repo/.work/tmp"
scratch=$(mktemp -d "$repo/.work/tmp/qualification-controls.XXXXXX")
finish() {
    status=$1
    signal=${2:-}
    trap - EXIT INT TERM
    rm -rf "$scratch"
    if [ -n "$signal" ]; then
        printf 'negative-controls: interrupted\n' >&2
        kill -s "$signal" "$$"
    fi
    exit "$status"
}
trap 'finish "$?"' EXIT
trap 'finish 130 INT' INT
trap 'finish 143 TERM' TERM
host_target=$("$qualification" host-target)

expect_status() {
    expected_status=$1
    expected_rc=$2
    label=$3
    row=$4
    log=$5
    status=$("$qualification" case-status "$row" "$log" "$host_target") && rc=0 || rc=$?
    if [ "$status" != "$expected_status" ] || { [ "$expected_rc" -eq 0 ] && [ "$rc" -ne 0 ]; } || { [ "$expected_rc" -ne 0 ] && [ "$rc" -eq 0 ]; }; then
        printf 'negative-controls: %s: expected %s rc=%s, got %s rc=%s\n' \
            "$label" "$expected_status" "$expected_rc" "$status" "$rc" >&2
        exit 1
    fi
    printf 'negative-controls: %s: %s as intended\n' "$label" "$status"
}

printf 'seeded/case: not-run (host is not Linux)\ntestingx: 1 passed, 0 failed, 0 skipped (of 1 total)\nALL TESTS PASSED\n' > "$scratch/fake.log"
printf 'testingx: 2 passed, 0 failed, 0 skipped (of 2 total)\nxsh-contract: case seeded/real pass\nALL TESTS PASSED\n' > "$scratch/real.log"
printf 'testingx: 3 passed, 0 failed, 0 skipped (of 3 total)\nxsh-contract: case seeded/present pass\nALL TESTS PASSED\n' > "$scratch/partial.log"

fake_count=$("$qualification" executed-count "$scratch/fake.log")
real_count=$("$qualification" executed-count "$scratch/real.log")
fake_skips=$("$qualification" not-run-count "$scratch/fake.log")
if [ "$fake_count" -ne 0 ] || [ "$real_count" -ne 2 ] || [ "$fake_skips" -ne 1 ]; then
    printf 'negative-controls: accounting: expected 0/2/1, got %s/%s/%s\n' \
        "$fake_count" "$real_count" "$fake_skips" >&2
    exit 1
fi
printf 'negative-controls: accounting: not-run success counts as 0 executed work\n'

expect_status missing-runner 1 missing-runner \
    "$(printf 'seeded/missing\tseeded-origin\t-\tany\tnone\tbehavior\trequired')" \
    ''
expect_status no-execution 1 fake-not-run-success \
    "$(printf 'seeded/fake\tseeded-origin\tseeded\tany\tnone\tbehavior\trequired')" \
    "$scratch/fake.log"
expect_status unavailable 1 missing-capability \
    "$(printf 'seeded/unavailable\tseeded-origin\tseeded\tany\tdocker\tbehavior\trequired')" \
    "$scratch/real.log"
expect_status skipped-capability 0 supplementary-capability \
    "$(printf 'seeded/supplementary\tseeded-origin\tseeded\tany\tdocker\tbehavior\tsupplementary')" \
    "$scratch/real.log"
expect_status skipped-target 0 other-target \
    "$(printf 'seeded/other-target\tseeded-origin\tseeded\tlinux\tnone\tbehavior\trequired')" \
    "$scratch/real.log"
expect_status passed 0 real-runner-output \
    "$(printf 'seeded/real\tseeded-origin\tseeded\tany\tnone\tbehavior\trequired')" \
    "$scratch/real.log"
expect_status case-not-executed 1 missing-required-case \
    "$(printf 'seeded/absent\tseeded-origin\tseeded\tany\tnone\tbehavior\trequired')" \
    "$scratch/partial.log"
expect_status passed 0 unrelated-cases-still-pass \
    "$(printf 'seeded/present\tseeded-origin\tseeded\tany\tnone\tbehavior\trequired')" \
    "$scratch/partial.log"

printf 'negative-controls: 9/9 controls behaved as intended\n'
"$script_dir/qualification-results-controls.sh"
