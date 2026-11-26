#!/bin/sh
# Native Linux qualification: Linux isolation equivalent to scripts/gate.sh,
# required profiles, retained evidence, and honest execution classification.
set -eu
cd "$(dirname "$0")/.."
repo=$PWD

die() {
    printf 'gate-linux: %s\n' "$*" >&2
    exit 1
}

usage() {
    printf 'usage: %s M0|M1|M2|M3|M4|isolation|offline|all\n' "$0" >&2
}

[ "$(uname -s)" = Linux ] || die 'gate-linux requires a Linux host; use scripts/gate.sh on macOS'

mode=${1:-}
case "$mode" in
    M0|M1|M2|M3|M4|isolation|offline|all) ;;
    *) usage; exit 2 ;;
esac
if [ "$#" -ne 1 ]; then
    usage
    exit 2
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/bpoz-gate-linux.XXXXXX") || die 'cannot create scratch directory'
results_dir="$repo/zig-out/linux-qualification"
logs_dir="$results_dir/logs"
cleanup() {
    status=$?
    trap - EXIT INT TERM HUP QUIT
    rm -rf "$work" || :
    exit "$status"
}
signal_cleanup() {
    signal=$1
    printf 'gate-linux: interrupted by %s\n' "$signal" >&2
    trap - EXIT INT TERM HUP QUIT
    rm -rf "$work" || :
    trap - "$signal"
    kill -s "$signal" "$$"
}
trap cleanup EXIT
trap 'signal_cleanup INT' INT
trap 'signal_cleanup TERM' TERM
trap 'signal_cleanup HUP' HUP
trap 'signal_cleanup QUIT' QUIT
case "$work/" in
    "$repo/"*) die "scratch directory must live outside the checkout: $work" ;;
esac

install_shims() {
    shim_bin="$work/bin"
    mkdir -p "$shim_bin"
    cp tests/gates/linux/sandbox-exec tests/gates/linux/docker tests/gates/linux/tar "$shim_bin/"
    chmod +x "$shim_bin/sandbox-exec" "$shim_bin/docker" "$shim_bin/tar"
    for shim in sandbox-exec tar; do
        if [ ! -e "/usr/local/bin/$shim" ]; then
            cp "$shim_bin/$shim" "/usr/local/bin/$shim"
            chmod +x "/usr/local/bin/$shim"
        fi
    done
    PATH="$shim_bin:$PATH"
    export PATH
}

sandbox_profile() {
    printf '%s' '(version 1)(allow network-inbound (local ip "localhost:*"))(deny network-inbound)(allow network-outbound (remote ip "localhost:*"))(deny network-outbound)(allow system-socket (socket-domain AF_UNIX))'
    for path in libs vendor scripts tests toolchain build build.zig build.zig.zon provenance.json zig .work/toolchain .zig-cache zig-out; do
        printf '(deny file-read* (subpath "%s/%s"))' "$repo" "$path"
    done
    printf '%s' '(allow default)'
}

make_sentinel() {
    sentinel="$work/sentinel"
    mkdir -p "$sentinel"
    for tool in curl wget ssh nc; do
        cat > "$sentinel/$tool" <<EOF
#!/bin/sh
echo "SENTINEL REACHED: $tool \$*" >> "\$SENTINEL_LOG"
echo "gate-linux: external $tool was invoked" >&2
exit 42
EOF
        chmod +x "$sentinel/$tool"
    done
    SENTINEL_LOG="$work/sentinel.log"
    export SENTINEL_LOG
}

compiler_workspace() {
    workspace_dir=$1
    mkdir -p "$workspace_dir/compiler/toolchain" "$workspace_dir/cache"
    cp zig "$workspace_dir/compiler/zig"
    chmod +x "$workspace_dir/compiler/zig"
    for file in manifest.json SHA256SUMS zig.minisign.pub; do
        cp "toolchain/$file" "$workspace_dir/compiler/toolchain/$file"
    done
    version=$(awk -F= '$1 == "version" { print $2; exit }' zig)
    case "$(uname -m)" in
        x86_64|amd64) archive="zig-x86_64-linux-$version.tar.xz" ;;
        aarch64|arm64) archive="zig-aarch64-linux-$version.tar.xz" ;;
        *) die "unsupported Linux architecture: $(uname -m)" ;;
    esac
    for file in "$archive" "$archive.minisig"; do
        cp "toolchain/$file" "$workspace_dir/compiler/toolchain/$file"
    done
}

check_success_line() {
    log=$1
    line=$2
    label=$3
    hits=$(rg -F -c "$line" "$log" || :)
    if [ "$hits" != 1 ]; then
        printf 'gate-linux: %s success-line count is %s, expected 1\n' "$label" "$hits" >&2
        cat "$log" >&2
        return 1
    fi
}

check_fresh_cache() {
    cache=$1
    label=$2
    cache_files="$work/cache-files"
    find "$cache" -type f -print > "$cache_files" || return 1
    cached_file=$(awk 'NR == 1 { print; exit }' "$cache_files")
    if [ -z "$cached_file" ]; then
        printf 'gate-linux: %s did not populate a fresh compiler cache\n' "$label" >&2
        return 1
    fi
}

check_sentinel() {
    if [ -f "$SENTINEL_LOG" ]; then
        echo 'gate-linux: FAIL; an external tool was reached' >&2
        cat "$SENTINEL_LOG" >&2
        return 1
    fi
}

run_milestone() {
    install_shims
    printf '== gate-linux: milestone %s ==\n' "$1"
    ./scripts/gate.sh "$1"
}

run_isolation() {
    install_shims
    make_sentinel
    profile=$(sandbox_profile)
    ws="$work/isolation"
    compiler_workspace "$ws"
    mkdir -p "$ws/gate-linux/src"
    cp tests/gates/linux/src/main.zig "$ws/gate-linux/src/main.zig"
    cp tests/gates/linux/probe.py "$ws/gate-linux/probe.py"
    (
        cd "$ws/gate-linux" || exit 1
        "$ws/compiler/zig" build-exe src/main.zig -femit-bin=isolation-consumer
    ) || die 'could not build the Linux isolation consumer'

    zig_line='gate linux: PASS; local peers reachable, egress denied, source hidden, child status propagated'
    py_line='gate linux: PASS; loopback TCP and AF_UNIX work while external TCP is unreachable'
    run_isolated() {
        label=$1
        dir=$2
        cache=$3
        log="$work/isolation-$label.log"
        status=0
        (
            cd "$dir/gate-linux" || exit 1
            PATH="$sentinel:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            export PATH
            ZIG_GLOBAL_CACHE_DIR="$cache/global"
            ZIG_LOCAL_CACHE_DIR="$cache/local"
            export ZIG_GLOBAL_CACHE_DIR ZIG_LOCAL_CACHE_DIR
            BPOZ_LINUX_SOURCE_PATH="$repo/libs/stdx/src/root.zig"
            export BPOZ_LINUX_SOURCE_PATH
            sandbox-exec -p "$profile" "$dir/compiler/zig" build-exe src/main.zig -femit-bin=isolation-consumer > "$log" 2>&1 || exit 1
            sandbox-exec -p "$profile" ./isolation-consumer >> "$log" 2>&1 || exit 1
            sandbox-exec -p "$profile" python3 probe.py >> "$log" 2>&1 || exit 1
        ) || status=$?
        if [ "$status" -ne 0 ]; then
            cat "$log" >&2
            return "$status"
        fi
        check_success_line "$log" "$zig_line" "isolation $label" || return 1
        check_success_line "$log" "$py_line" "isolation $label" || return 1
        check_fresh_cache "$cache" "isolation $label"
    }

    mkdir -p "$work/cache/isolation-fresh/global" "$work/cache/isolation-fresh/local" \
        "$work/cache/isolation-relocated/global" "$work/cache/isolation-relocated/local"
    run_isolated fresh "$ws" "$work/cache/isolation-fresh"
    relocated="$work/relocated/isolation"
    mkdir -p "$work/relocated"
    mv "$ws" "$relocated"
    run_isolated relocated "$relocated" "$work/cache/isolation-relocated"
    check_sentinel
    printf 'gate-linux: isolation PASS; loopback and AF_UNIX preserved, egress and source reads denied, child status propagated, fresh and relocated caches\n'
}

run_offline() {
    install_shims
    make_sentinel
    profile=$(sandbox_profile)
    snapshot="$work/offline.tar"
    git -C "$repo" archive --format=tar -o "$snapshot" HEAD || die 'git archive failed'
    for label in checkout relocated; do
        dir="$work/offline-$label"
        mkdir -p "$dir" "$work/cache/offline-$label/global" "$work/cache/offline-$label/local"
        tar -xf "$snapshot" -C "$dir" || die "snapshot extraction failed for $label"
        (
            cd "$dir" || exit 1
            git init -q
            git -c user.email=offline@invalid -c user.name=offline add -A
            git -c user.email=offline@invalid -c user.name=offline commit -qm 'offline snapshot'
        ) || die "could not initialise the $label checkout"
        log="$work/offline-$label.log"
        status=0
        (
            cd "$dir" || exit 1
            PATH="$sentinel:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            export PATH
            ZIG_GLOBAL_CACHE_DIR="$work/cache/offline-$label/global"
            ZIG_LOCAL_CACHE_DIR="$work/cache/offline-$label/local"
            export ZIG_GLOBAL_CACHE_DIR ZIG_LOCAL_CACHE_DIR
            unset ZIG_LIB_DIR ZIG_EXE || true
            printf '== offline %s: ./zig version ==\n' "$label" >> "$log"
            sandbox-exec -p "$profile" ./zig version >> "$log" 2>&1 || exit 1
            for lane in check stdx component graph; do
                case "$lane" in
                    check) set -- build check ;;
                    stdx) set -- build test-unit -Dmodule=stdx ;;
                    component) set -- build test-component ;;
                    graph) set -- build graph ;;
                esac
                printf '== offline %s: ./zig %s ==\n' "$label" "$*" >> "$log"
                sandbox-exec -p "$profile" ./zig "$@" >> "$log" 2>&1 || exit 1
            done
        ) || status=$?
        if [ "$status" -ne 0 ]; then
            cat "$log" >&2
            return "$status"
        fi
        check_fresh_cache "$work/cache/offline-$label" "offline $label" || return 1
    done
    check_sentinel
    printf 'gate-linux: offline PASS; committed tree, isolated reads, independent caches, relocated checkout\n'
}

run_test_lanes() {
    printf '== gate-linux: required test and fuzz lanes ==\n'
    status=0
    ./zig build test-xsh-contract || status=1
    ./zig build test-component || status=1
    ./zig build fuzz -Dmodule=http || status=1
    ./zig build test-unit -Dmodule=stdx || status=1
    sys_log="$work/sys-unit.log"
    ./zig build test-unit -Dmodule=sys > "$sys_log" 2>&1 || status=1
    cat "$sys_log"
    if ! rg -Fq 'sys netlink live: nlctrl=' "$sys_log" ||
        ! rg -Fq 'RTM_GETLINK=ran' "$sys_log"; then
        printf 'gate-linux: the live netlink cases did not execute; linux is unqualified\n' >&2
        status=1
    fi
    registry="$repo/tests/xsh-contract/registry.tsv"
    modules_raw="$work/modules.raw"
    modules="$work/modules.txt"
    awk -F '\t' '$6 == "behavior" && $7 == "required" && $3 != "-" && $3 != "sys" { print $3 }' "$registry" > "$modules_raw" || die 'could not read the qualification registry'
    sort -u "$modules_raw" > "$modules" || die 'could not sort the required modules'
    modules=$(cat "$modules")
    [ -n "$modules" ] || die 'no required contract modules found in the registry'
    while IFS= read -r module; do
        [ -n "$module" ] || continue
        printf 'gate-linux: ./zig build test-unit -Dmodule=%s\n' "$module"
        ./zig build test-unit "-Dmodule=$module" || status=1
    done <<EOF
$modules
EOF
    return "$status"
}

all_profiles() {
    execution=${VERIFY_EXECUTION:-}
    case "$execution" in
        native|emulated) ;;
        *) die 'all requires VERIFY_EXECUTION=native or VERIFY_EXECUTION=emulated' ;;
    esac
    mkdir -p "$logs_dir" || die 'cannot create the results directory'
    records="$work/records.jsonl"
    : > "$records"

    revision=$(git -C "$repo" rev-parse HEAD)
    compiler=$(./zig version)
    zig_env=$(./zig env)
    target=$(printf '%s\n' "$zig_env" | awk -F'"' '/^    \.target = / { print $2 }')
    [ -n "$target" ] || die 'the bundled compiler did not report a native target'
    capabilities=$(python3 tests/gates/linux/capabilities.py)

    record() {
        name=$1
        exec_class=$2
        record_status=$3
        detail=$4
        jaq -n -c -f tests/gates/linux/profile-record.jq \
            --arg name "$name" --arg execution "$exec_class" --arg status "$record_status" \
            --arg detail "$detail" >> "$records"
    }

    if [ "$execution" = emulated ]; then
        for name in isolation M0 M1 M2 M3 M4 offline tests; do
            record "$name" emulated unavailable 'Rosetta kills every zig invocation; no lane executed'
            printf 'gate-linux: %s UNAVAILABLE; emulated execution has no executed lanes\n' "$name"
        done
    else
        for name in isolation M0 M1 M2 M3 M4 offline tests; do
            printf '== gate-linux: profile %s ==\n' "$name"
            profile_status=0
            case "$name" in
                isolation) run_isolation > "$logs_dir/$name.log" 2>&1 || profile_status=$? ;;
                M0|M1|M2|M3|M4) run_milestone "$name" > "$logs_dir/$name.log" 2>&1 || profile_status=$? ;;
                offline) run_offline > "$logs_dir/$name.log" 2>&1 || profile_status=$? ;;
                tests) run_test_lanes > "$logs_dir/$name.log" 2>&1 || profile_status=$? ;;
            esac
            cat "$logs_dir/$name.log"
            if [ "$profile_status" -eq 0 ]; then
                outcome=pass
            else
                outcome=fail
            fi
            record "$name" native "$outcome" "exit $profile_status; see logs/$name.log"
            printf 'gate-linux: %s %s\n' "$name" "$outcome"
        done
    fi

    host=$(uname -sm)
    jaq -s -f tests/gates/linux/results.jq \
        --arg revision "$revision" --arg host "$host" --arg target "$target" \
        --arg compiler "$compiler" --arg execution "$execution" \
        --argjson capabilities "$capabilities" \
        "$records" > "$results_dir/results.json.tmp" || die 'could not write results.json'
    mv "$results_dir/results.json.tmp" "$results_dir/results.json"
    printf 'gate-linux: results at %s/results.json\n' "$results_dir"

    failed=$(jaq -r '[.profiles[] | select(.status == "fail" or .status == "unavailable")] | length' "$results_dir/results.json")
    if [ "$failed" -ne 0 ]; then
        die "$failed required profiles did not pass"
    fi
    printf 'gate-linux: all required profiles passed\n'
}

case "$mode" in
    M0|M1|M2|M3|M4) run_milestone "$mode" ;;
    isolation) run_isolation ;;
    offline) run_offline ;;
    all) all_profiles ;;
esac
