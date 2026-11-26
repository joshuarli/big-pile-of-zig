#!/bin/sh
set -eu
script_dir=$(dirname "$0")
cd "$script_dir/.."
repo=$PWD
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
output=$(mktemp -d "$repo/zig-out/verify/run.XXXXXX")
scratch=$(mktemp -d "$repo/.work/tmp/verify.XXXXXX")
checkout="$scratch/checkout"
cleanup() {
    if [ -e "$checkout/.git" ]; then
        git -C "$repo" worktree remove --force "$checkout" || return 1
    fi
    rmdir "$scratch"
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
        test-*)
            awk '
                /^testingx: [0-9]+ passed, [0-9]+ failed,/ { count += $2 + $4 }
                /^[0-9]+ of [0-9]+ tests? passed/ { count += $3 }
                /\+- run test / {
                    sub(/^.*\+- run test /, "")
                    for (i = 2; i <= NF; i++) {
                        if ($i ~ /^pass,?$/ && $(i - 1) ~ /^[0-9]+$/) count += $(i - 1)
                        if ($i ~ /^fail,?$/ && $(i - 1) ~ /^[0-9]+$/) count += $(i - 1)
                    }
                }
                END { print count + 0 }
            ' "$2"
            ;;
        *)
            awk '/\+- run / && / (success|failure)( |$)/ { count++ } END { print count + 0 }' "$2"
            ;;
    esac
}

result=0
if ! expect_unsupported test-component http; then result=1; fi
if ! expect_unsupported fuzz ziglint; then result=1; fi

records="$output/lanes.jsonl"
lanes="check test-unit test-component test-integration test-e2e lint lint-proof docs graph export-check gate gate-m1 gate-m2 gate-m3 gate-m4 offline-check"
for lane in $lanes; do
    log="$output/$lane.log"
    printf '== verify: ./zig build %s ==\n' "$lane"
    status=0
    ./zig build "$lane" "-Dcrypto=$crypto" --summary all --color off > "$log" 2>&1 || status=$?
    count=$(executed_count "$lane" "$log")
    case "$lane" in
        test-*) kind=tests ;;
        *) kind='jobs' ;;
    esac
    if [ "$status" -ne 0 ] || [ "$count" -eq 0 ]; then
        printf 'verify: %s failed or ran no %s, see %s\n' "$lane" "$kind" "$log" >&2
        result=1
        outcome=failed
    else
        printf 'verify: %s ran %s %s, see %s\n' "$lane" "$count" "$kind" "$log"
        outcome=passed
    fi
    jaq -n -c --arg job "$lane" --arg log "$lane.log" --arg kind "$kind" \
        --arg outcome "$outcome" --argjson exit_code "$status" --argjson count "$count" \
        "{job: \$job, log: \$log, count_kind: \$kind, executed_count: \$count, status: \$outcome, exit_code: \$exit_code}" \
        >> "$records"
done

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

jaq -s --arg revision "$revision" --arg host "$host" --arg target "$target" \
    --arg crypto "$crypto" --arg compiler "$compiler" --arg execution "$execution" \
    --argjson exit_code "$result" \
    "{revision: \$revision, host: \$host, target: \$target, crypto: \$crypto, compiler: \$compiler, execution: \$execution, exit_code: \$exit_code, lanes: .}" \
    "$records" > "$output/results.json.tmp"
mv "$output/results.json.tmp" "$output/results.json"
printf 'verify: results at %s/results.json\n' "$output"
finish "$result"
