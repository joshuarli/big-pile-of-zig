#!/bin/sh
set -eu
script_dir=$(dirname "$0")
cd "$script_dir/.."
repo=$PWD
qualification=./tests/xsh-contract/qualification.sh
crypto=${1:-auto}
execution=${2:-${VERIFY_EXECUTION:-}}
case "$execution" in
    native|emulated) ;;
    *)
        echo "verify: execution classification required: pass native or emulated as the second argument or in VERIFY_EXECUTION" >&2
        echo "verify: a containerized compiler cannot reliably self-classify emulated execution, so the caller must attest it" >&2
        exit 2
        ;;
esac
revision=$(git rev-parse HEAD)
host=$(uname -sm)

mkdir -p "$repo/zig-out/verify" "$repo/.work/tmp"
rm -f "$repo/zig-out/verify/latest.json"
output=$(mktemp -d "$repo/zig-out/verify/run.XXXXXX")
scratch=$(mktemp -d "$repo/.work/tmp/verify.XXXXXX")
checkout="$scratch/checkout"
cleanup() {
    if [ -e "$checkout/.git" ]; then
        git -C "$repo" worktree remove --force "$checkout" || return 1
    fi
    rm -rf "$scratch"
}
finish() {
    status=$1
    signal=${2:-}
    trap - EXIT INT TERM
    cd "$repo"
    if ! cleanup; then
        printf 'verify: could not remove %s\n' "$scratch" >&2
        if [ "$status" -eq 0 ]; then status=1; fi
    fi
    if [ -n "$signal" ]; then
        printf 'verify: interrupted, logs in %s\n' "$output" >&2
        kill -s "$signal" "$$"
    fi
    exit "$status"
}
trap 'finish "$?"' EXIT
trap 'finish 130 INT' INT
trap 'finish 143 TERM' TERM

git worktree add --quiet --detach "$checkout" "$revision"
cd "$checkout"
unset ZIG_LOCAL_CACHE_DIR ZIG_LOCAL_PKG_DIR
compiler=$(./zig version)
zig_env=$(./zig env)
target=$(printf '%s\n' "$zig_env" | awk -F'"' '/^    \.target = / { print $2 }')
if [ -z "$target" ]; then
    echo "verify: bundled Zig did not report its native target" >&2
    exit 1
fi

expect_unsupported() {
    lane=$1
    module=$2
    log="$output/$lane-$module-rejection.log"
    if ./zig build "$lane" "-Dmodule=$module" > "$log" 2>&1; then
        printf 'verify: %s accepted %s, see %s\n' "$lane" "$module" "$log" >&2
        return 1
    fi
    if ! rg -Fq "$lane: no compatible work for $module" "$log"; then
        cat "$log" >&2
        return 1
    fi
    printf 'verify: %s rejected %s\n' "$lane" "$module"
}

executed_count() {
    case "$1" in
        test-*) "$qualification" executed-count "$2" ;;
        *) awk '/\+- run / && / (success|failure)( |$)/ { count++ } END { print count + 0 }' "$2" ;;
    esac
}

result=0
if ! expect_unsupported test-component http; then result=1; fi
if ! expect_unsupported fuzz ziglint; then result=1; fi

records="$output/lanes.jsonl"
lanes="check test-unit test-component test-integration test-e2e test-xsh-contract lint lint-proof docs graph export-check gate gate-m1 gate-m2 gate-m3 gate-m4 offline-check"
for lane in $lanes; do
    log="$output/$lane.log"
    printf '== verify: ./zig build %s ==\n' "$lane"
    status=0
    ./zig build "$lane" "-Dcrypto=$crypto" --summary all --color off > "$log" 2>&1 || status=$?
    count=$(executed_count "$lane" "$log")
    notrun=$("$qualification" not-run-count "$log")
    case "$lane" in
        test-*) kind=tests ;;
        *) kind='jobs' ;;
    esac
    if [ "$status" -ne 0 ] || [ "$count" -eq 0 ]; then
        printf 'verify: %s failed or ran no %s, see %s\n' "$lane" "$kind" "$log" >&2
        result=1
        outcome=failed
    else
        printf 'verify: %s ran %s %s (%s not-run), see %s\n' "$lane" "$count" "$kind" "$notrun" "$log"
        outcome=passed
    fi
    jaq -n -c --arg job "$lane" --arg log "$lane.log" --arg kind "$kind" \
        --arg outcome "$outcome" --argjson exit_code "$status" --argjson count "$count" \
        --argjson skipped "$notrun" \
        "{job: \$job, log: \$log, count_kind: \$kind, executed_count: \$count, skipped_count: \$skipped, status: \$outcome, exit_code: \$exit_code}" \
        >> "$records"
done

fuzz_log="$output/fuzz-http.log"
printf '== verify: ./zig build fuzz -Dmodule=http ==\n'
fuzz_status=0
./zig build fuzz -Dmodule=http --summary all --color off > "$fuzz_log" 2>&1 || fuzz_status=$?
fuzz_count=$("$qualification" executed-count "$fuzz_log")
if [ "$fuzz_status" -ne 0 ] || [ "$fuzz_count" -eq 0 ]; then
    printf 'verify: fuzz-http failed or ran no tests, see %s\n' "$fuzz_log" >&2
    result=1
    fuzz_outcome=failed
else
    printf 'verify: fuzz-http ran %s tests, see %s\n' "$fuzz_count" "$fuzz_log"
    fuzz_outcome=passed
fi
jaq -n -c --arg job fuzz-http --arg log fuzz-http.log --arg kind tests \
    --arg outcome "$fuzz_outcome" --argjson exit_code "$fuzz_status" --argjson count "$fuzz_count" \
    "{job: \$job, log: \$log, count_kind: \$kind, executed_count: \$count, status: \$outcome, exit_code: \$exit_code}" \
    >> "$records"

qualification_records="$output/qualification.jsonl"
qualification_registry="$repo/tests/xsh-contract/registry.tsv"
host_target=$("$qualification" host-target)
case ${BPOZ_QUALIFICATION_SEED:-} in
    '')
        ;;
    missing-runner)
        qualification_registry="$scratch/qualification-registry.tsv"
        cp "$repo/tests/xsh-contract/registry.tsv" "$qualification_registry"
        printf 'digest/md5\ttests/xsh/stdlib/hash.xsh::test_hash_digests_checksums_and_digest_methods\t-\tany\tnone\tbehavior\trequired\n' >> "$qualification_registry"
        printf 'verify: seeded required qualification case with no runner\n'
        ;;
    *)
        printf 'verify: unknown qualification seed: %s\n' "$BPOZ_QUALIFICATION_SEED" >&2
        result=1
        ;;
esac

fixture_log="$output/xsh-fixtures.log"
printf '== verify: xsh fixture validation ==\n'
fixture_status=0
# Full committed inventory, not individually requested platform observations.
# The missing-runner seed below is only a case-status control, not an oracle case.
./scripts/xsh-oracle.sh check > "$fixture_log" 2>&1 || fixture_status=$?
fixture_ok=$(awk '/^ok / { count++ } END { print count + 0 }' "$fixture_log")
fixture_unmeasured=$(awk '/^needs_environment / { count++ } END { print count + 0 }' "$fixture_log")
if [ "$fixture_status" -ne 0 ] || [ "$fixture_ok" -lt 154 ] || [ "$fixture_unmeasured" -ne 0 ]; then
    printf 'verify: xsh fixtures failed, validated %s (minimum 154); %s needs environment, see %s\n' "$fixture_ok" "$fixture_unmeasured" "$fixture_log" >&2
    result=1
    fixture_outcome=failed
else
    printf 'verify: xsh fixtures validated %s cases, see %s\n' "$fixture_ok" "$fixture_log"
    fixture_outcome=passed
fi
jaq -n -c --arg job xsh-fixtures --arg log xsh-fixtures.log --arg kind fixtures \
    --arg outcome "$fixture_outcome" --argjson exit_code "$fixture_status" --argjson count "$fixture_ok" \
    "{job: \$job, log: \$log, count_kind: \$kind, executed_count: \$count, status: \$outcome, exit_code: \$exit_code}" \
    >> "$records"

module_logs="$scratch/qualification-logs"
mkdir -p "$module_logs"
modules=$(awk -F '\t' '$6 == "behavior" && $7 == "required" && $3 != "-" && !seen[$3]++ { print $3 }' "$qualification_registry")
for module in $modules; do
    log="$output/qualification-$module.log"
    printf '== verify: qualification runner %s ==\n' "$module"
    runner_status=0
    module_cache="$scratch/cache-$module"
    mkdir -p "$module_cache"
    ./zig build test-unit "-Dmodule=$module" --cache-dir "$module_cache" --summary all --color off > "$log" 2>&1 || runner_status=$?
    cp "$log" "$module_logs/$module.log"
    count=$("$qualification" executed-count "$log")
    notrun=$("$qualification" not-run-count "$log")
    if [ "$runner_status" -ne 0 ] || [ "$count" -le 0 ]; then
        printf 'verify: qualification runner %s failed or ran no tests, see %s\n' "$module" "$log" >&2
        result=1
        runner_outcome=failed
    else
        printf 'verify: qualification runner %s ran %s tests (%s not-run), see %s\n' \
            "$module" "$count" "$notrun" "$log"
        runner_outcome=passed
    fi
    jaq -n -c --arg job "qualification-$module" --arg log "qualification-$module.log" --arg kind tests \
        --arg outcome "$runner_outcome" --argjson exit_code "$runner_status" --argjson count "$count" \
        --argjson skipped "$notrun" \
        "{job: \$job, log: \$log, count_kind: \$kind, executed_count: \$count, skipped_count: \$skipped, status: \$outcome, exit_code: \$exit_code}" \
        >> "$records"
done

case_count=0
while IFS='	' read -r case_path origin module target capability mode profile; do
    case_count=$((case_count + 1))
    if [ "$module" = '-' ]; then
        log="$fixture_log"
    else
        log="$module_logs/$module.log"
    fi
    row_spec=$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s' \
        "$case_path" "$origin" "$module" "$target" "$capability" "$mode" "$profile")
    status=$("$qualification" case-status "$row_spec" "$log" "$host_target") && case_rc=0 || case_rc=$?
    if [ "$case_rc" -ne 0 ]; then
        printf 'verify: qualification case %s: %s\n' "$case_path" "$status" >&2
        result=1
    fi
    jaq -n -c --arg case "$case_path" --arg origin "$origin" --arg runner "$module" \
        --arg mode "$mode" --arg profile "$profile" --arg status "$status" \
        --argjson ok "$case_rc" \
        "{case: \$case, origin: \$origin, runner: \$runner, mode: \$mode, profile: \$profile, status: \$status, satisfied: (\$ok == 0)}" \
        >> "$qualification_records"
done < "$qualification_registry"

jaq -s --arg registry "$qualification_registry" --arg host_target "$host_target" \
    --argjson fixture_ok "$fixture_ok" --argjson fixture_status "$fixture_status" \
    "{registry: \$registry, host_target: \$host_target, fixture_validation: {log: \"xsh-fixtures.log\", ok_cases: \$fixture_ok, exit_code: \$fixture_status}, cases: .}" \
    "$qualification_records" > "$output/qualification.json.tmp"
mv "$output/qualification.json.tmp" "$output/qualification.json"
printf 'verify: qualification evidence at %s/qualification.json (%s cases)\n' "$output" "$case_count"

ssh_log="$output/ssh-peers.log"
printf '== verify: ssh-peers ==\n'
ssh_status=0
./scripts/verify-ssh-peers.sh > "$ssh_log" 2>&1 || ssh_status=$?
ssh_counts=$(awk '/^ssh-peers: PASS [0-9]+ SKIP [0-9]+ FAIL [0-9]+$/ { print $3, $5, $7; exit }' "$ssh_log")
ssh_pass=${ssh_counts%% *}
ssh_rest=${ssh_counts#* }
ssh_skip=${ssh_rest%% *}
ssh_fail=${ssh_rest##* }
if [ "$ssh_status" -ne 0 ] || [ "${ssh_pass:-0}" -lt 8 ] || [ "${ssh_fail:-0}" -ne 0 ]; then
    printf 'verify: ssh-peers failed, see %s\n' "$ssh_log" >&2
    result=1
    ssh_outcome=failed
else
    printf 'verify: ssh-peers ran %s passing scenarios, %s skipped, see %s\n' "$ssh_pass" "$ssh_skip" "$ssh_log"
    ssh_outcome=passed
fi
jaq -n -c --arg log ssh-peers.log --arg kind scenarios --arg status "$ssh_outcome" \
    --argjson exit_code "$ssh_status" --argjson count "${ssh_pass:-0}" \
    --argjson skipped "${ssh_skip:-0}" \
    "{job: \"ssh-peers\", log: \$log, count_kind: \$kind, executed_count: \$count, skipped_count: \$skipped, status: \$status, exit_code: \$exit_code}" \
    >> "$records"

qualification_json=$(jaq -c . "$output/qualification.json")
jaq -s --arg revision "$revision" --arg host "$host" --arg target "$target" \
    --arg crypto "$crypto" --arg compiler "$compiler" --arg execution "$execution" \
    --argjson exit_code "$result" --argjson qualification "$qualification_json" \
    "{revision: \$revision, host: \$host, target: \$target, crypto: \$crypto, compiler: \$compiler, execution: \$execution, exit_code: \$exit_code, lanes: ., qualification: \$qualification}" \
    "$records" > "$output/results.json.tmp"
mv "$output/results.json.tmp" "$output/results.json"
cp "$output/results.json" "$repo/zig-out/verify/latest.json"
printf 'verify: results at %s/results.json\n' "$output"
finish "$result"
