#!/bin/sh
set -eu
results=${1:-zig-out/verify/latest.json}
if [ ! -f "$results" ]; then
    printf 'qualification-results: results.json not found: %s\n' "$results" >&2
    exit 1
fi
revision=$(jaq -r '.revision' "$results")
compiler=$(jaq -r '.compiler' "$results")
target=$(jaq -r '.target' "$results")
execution=$(jaq -r '.execution' "$results")
head=$(git rev-parse HEAD)
if [ "$revision" != "$head" ]; then
    printf 'qualification-results: revision %s does not match HEAD %s\n' "$revision" "$head" >&2
    exit 1
fi
case "$execution" in
    native | emulated) ;;
    *)
        printf 'qualification-results: no execution attestation\n' >&2
        exit 1
        ;;
esac
if [ -z "$compiler" ] || [ "$compiler" = null ]; then
    printf 'qualification-results: no compiler identity recorded\n' >&2
    exit 1
fi

script_dir=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
registry="$script_dir/registry.tsv"
expected_cases=$(awk 'END { print NR + 0 }' "$registry")
expected_behavior=$(awk -F '\t' '$6 == "behavior" && $7 == "required" { count++ } END { print count + 0 }' "$registry")
expected_fixtures=$(awk -F '\t' '$6 == "fixture" { count++ } END { print count + 0 }' "$registry")

case_total=$(jaq -r '.qualification.cases | length' "$results")
behavior_total=$(jaq -r '[.qualification.cases[] | select(.mode == "behavior" and .profile == "required")] | length' "$results")
fixture_total=$(jaq -r '[.qualification.cases[] | select(.mode == "fixture")] | length' "$results")
unsatisfied=$(jaq -r '[.qualification.cases[] | select(.satisfied | not)] | length' "$results")
fixture_ok=$(jaq -r '.qualification.fixture_validation.ok_cases // empty' "$results")
fixture_exit=$(jaq -r '.qualification.fixture_validation.exit_code // empty' "$results")
top_exit=$(jaq -r '.exit_code // empty' "$results")
for value in "$fixture_ok" "$fixture_exit" "$top_exit"; do
    case "$value" in
        ''|*[!0-9]*)
            printf 'qualification-results: missing or non-numeric evidence value: %s\n' "$value" >&2
            exit 1
            ;;
    esac
done
failed_lanes=$(jaq -r '[.lanes[] | select(.status != "passed" or (.exit_code // 1) != 0)] | length' "$results")
zero_tests=$(jaq -r '[.lanes[] | select(.count_kind == "tests" and .executed_count == 0)] | length' "$results")

if [ "$case_total" -ne "$expected_cases" ] ||
    [ "$behavior_total" -ne "$expected_behavior" ] ||
    [ "$fixture_total" -ne "$expected_fixtures" ]; then
    printf 'qualification-results: case set cases=%s behavior=%s fixtures=%s, expected %s/%s/%s\n' \
        "$case_total" "$behavior_total" "$fixture_total" \
        "$expected_cases" "$expected_behavior" "$expected_fixtures" >&2
    exit 1
fi
if [ "$fixture_exit" -ne 0 ] || [ "$fixture_ok" -lt "$expected_cases" ]; then
    printf 'qualification-results: fixture validation exit=%s ok=%s, expected exit=0 ok>=%s\n' \
        "$fixture_exit" "$fixture_ok" "$expected_cases" >&2
    exit 1
fi
if [ "$top_exit" -ne 0 ] || [ "$failed_lanes" -ne 0 ] || [ "$unsatisfied" -ne 0 ] || [ "$zero_tests" -ne 0 ]; then
    printf 'qualification-results: exit=%s failed_lanes=%s unsatisfied=%s zero_work_lanes=%s\n' \
        "$top_exit" "$failed_lanes" "$unsatisfied" "$zero_tests" >&2
    exit 1
fi

expected_lanes="check test-unit test-component test-integration test-e2e test-xsh-contract lint lint-proof docs graph export-check gate gate-m1 gate-m2 gate-m3 gate-m4 offline-check fuzz-http xsh-fixtures ssh-peers
$(awk -F '\t' '$6 == "behavior" && $7 == "required" && $3 != "-" { print "qualification-" $3 }' "$registry" | sort -u)"
expected_lane_count=$(printf '%s\n' "$expected_lanes" | tr ' ' '\n' | awk 'NF { count++ } END { print count + 0 }')
lane_count=$(jaq -r '.lanes | length' "$results")
if [ "$lane_count" -ne "$expected_lane_count" ]; then
    printf 'qualification-results: lanes=%s, expected %s\n' "$lane_count" "$expected_lane_count" >&2
    exit 1
fi
while IFS= read -r lane; do
    if ! jaq -e --arg lane "$lane" 'any(.lanes[]; .job == $lane)' "$results" >/dev/null; then
        printf 'qualification-results: missing required lane %s\n' "$lane" >&2
        exit 1
    fi
done <<EOF
$(printf '%s\n' "$expected_lanes" | tr ' ' '\n')
EOF
while IFS='	' read -r case_path _origin _module _target _capability _mode _profile; do
    if ! jaq -e --arg case "$case_path" 'any(.qualification.cases[]; .case == $case)' "$results" >/dev/null; then
        printf 'qualification-results: missing required case %s\n' "$case_path" >&2
        exit 1
    fi
done < "$registry"

printf 'qualification-results: revision=%s compiler=%s target=%s execution=%s cases=%s lanes=%s exit=0\n' \
    "$revision" "$compiler" "$target" "$execution" "$case_total" "$lane_count"
