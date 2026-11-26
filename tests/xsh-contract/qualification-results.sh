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
unsatisfied=$(jaq -r '[.qualification.cases[] | select(.satisfied | not)] | length' "$results")
fixture_ok=$(jaq -r '.qualification.fixture_validation.ok_cases' "$results")
zero_tests=$(jaq -r '[.lanes[] | select(.count_kind == "tests" and .executed_count == 0)] | length' "$results")
if [ "$unsatisfied" -ne 0 ] || [ "$fixture_ok" -lt 154 ] || [ "$zero_tests" -ne 0 ]; then
    printf 'qualification-results: unsatisfied cases=%s, fixture cases=%s, zero-work test lanes=%s\n' \
        "$unsatisfied" "$fixture_ok" "$zero_tests" >&2
    exit 1
fi
printf 'qualification-results: revision=%s compiler=%s target=%s execution=%s fixture_cases=%s cases=%s zero_work_lanes=0\n' \
    "$revision" "$compiler" "$target" "$execution" "$fixture_ok" \
    "$(jaq -r '.qualification.cases | length' "$results")"
