#!/bin/sh
set -eu
script_dir=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
repo=$(CDPATH='' cd -- "$script_dir/../.." && pwd -P)
registry="$script_dir/registry.tsv"
validator="$script_dir/qualification-results.sh"
mkdir -p "$repo/.work/tmp"
scratch=$(mktemp -d "$repo/.work/tmp/results-controls.XXXXXX")
finish() {
    status=$1
    trap - EXIT INT TERM
    rm -rf "$scratch"
    exit "$status"
}
finish_signal() {
    signal=$1
    trap - EXIT INT TERM
    rm -rf "$scratch"
    trap - "$signal"
    kill -s "$signal" "$$"
}
trap 'finish "$?"' EXIT
trap 'finish_signal INT' INT
trap 'finish_signal TERM' TERM

expected_cases=$(awk 'END { print NR + 0 }' "$registry")
if [ "$expected_cases" -le 0 ]; then
    printf 'results-controls: empty registry: %s\n' "$registry" >&2
    exit 1
fi

: > "$scratch/cases.jsonl"
while IFS='	' read -r case_path origin module _target _capability mode profile; do
    jaq -n -c --arg case "$case_path" --arg origin "$origin" --arg runner "$module" \
        --arg mode "$mode" --arg profile "$profile" \
        '{case: $case, origin: $origin, runner: $runner, mode: $mode, profile: $profile, status: "passed", satisfied: true}' \
        >> "$scratch/cases.jsonl"
done < "$registry"

: > "$scratch/lanes.jsonl"
for lane in check test-unit test-component test-integration test-e2e test-xsh-contract lint lint-proof docs graph export-check gate gate-m1 gate-m2 gate-m3 gate-m4 offline-check fuzz-http xsh-fixtures ssh-peers; do
    jaq -n -c --arg lane "$lane" '{job: $lane, status: "passed", exit_code: 0, count_kind: "jobs", executed_count: 1}' >> "$scratch/lanes.jsonl"
done
awk -F '\t' '$6 == "behavior" && $7 == "required" && $3 != "-" { print $3 }' "$registry" | sort -u > "$scratch/modules.txt"
[ -s "$scratch/modules.txt" ] || {
    printf 'results-controls: no required modules in %s\n' "$registry" >&2
    exit 1
}
while IFS= read -r module; do
    jaq -n -c --arg lane "qualification-$module" '{job: $lane, status: "passed", exit_code: 0, count_kind: "tests", executed_count: 1}' >> "$scratch/lanes.jsonl"
done < "$scratch/modules.txt"

revision=$(git -C "$repo" rev-parse HEAD)
cases_json=$(jaq -s . "$scratch/cases.jsonl")
lanes_json=$(jaq -s . "$scratch/lanes.jsonl")
write_results() {
    jaq -n \
        --arg revision "$revision" \
        --argjson cases "$cases_json" \
        --argjson lanes "$lanes_json" \
        --argjson fixture_ok "$expected_cases" \
        '{revision: $revision, compiler: "control", target: "control", execution: "native", exit_code: 0, lanes: $lanes, qualification: {registry: "control", host_target: "control", fixture_validation: {log: "control", ok_cases: $fixture_ok, exit_code: 0}, cases: $cases}}' \
        > "$scratch/results.json"
    if [ "$#" -gt 0 ] && [ -n "$1" ]; then
        jaq "$1" "$scratch/results.json" > "$scratch/next.json"
        mv "$scratch/next.json" "$scratch/results.json"
    fi
}

expect_validator() {
    expected_rc=$1
    label=$2
    filter=${3:-}
    write_results "$filter"
    "$validator" "$scratch/results.json" > /dev/null 2>&1 && rc=0 || rc=$?
    if [ "$rc" -ne "$expected_rc" ]; then
        printf 'results-controls: %s: expected rc=%s, got %s\n' "$label" "$expected_rc" "$rc" >&2
        exit 1
    fi
    printf 'results-controls: %s: rc=%s as intended\n' "$label" "$rc"
}

expect_validator 0 complete-evidence
expect_validator 1 unsuccessful-top-level-exit '.exit_code = 1'
expect_validator 1 failed-required-lane '.lanes[0].status = "failed" | .lanes[0].exit_code = 1'
expect_validator 1 missing-required-case 'del(.qualification.cases[0])'
expect_validator 1 missing-required-lane 'del(.lanes[0])'
expect_validator 1 unsatisfied-case '.qualification.cases[0].satisfied = false'
expect_validator 1 zero-work-test-lane '.lanes[0].count_kind = "tests" | .lanes[0].executed_count = 0'

printf 'results-controls: 7/7 validator controls behaved as intended\n'
