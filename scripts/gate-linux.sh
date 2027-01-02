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
    printf 'usage: %s M0|M1|M2|M3|M4|isolation|offline|tests|all|profiles PROFILE...\n' "$0" >&2
}

host_os=$(uname -s)
[ "$host_os" = Linux ] || die 'gate-linux requires a Linux host; use scripts/gate.sh on macOS'

# Container qualification explicitly selects the admitted locked runtime.
# Direct profiles acquire the same verified native runtime outside isolation.
qualification_admitted=0
qualification_xsh=${BPOZ_QUALIFICATION_XSH:-}
if [ -n "$qualification_xsh" ]; then
    [ "$qualification_xsh" = /opt/laputa/bpoz-qualification-xsh ] && [ -x "$qualification_xsh" ] ||
        die 'invalid selected qualification XSH runtime'
    qualification_admitted=1
fi

mode=${1:-}
case "$mode" in
    M0|M1|M2|M3|M4|isolation|offline|tests|all|profiles) ;;
    *) usage; exit 2 ;;
esac
if [ "$mode" = profiles ]; then
    if [ "$#" -lt 2 ]; then
        usage
        exit 2
    fi
elif [ "$#" -ne 1 ]; then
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

if [ "$qualification_admitted" -eq 0 ]; then
    case "$mode" in
        isolation|offline|all|profiles)
            qualification_xsh=$(scripts/qualification-xsh.sh --runtime-path) ||
                die 'cannot acquire locked direct-host XSH runtime'
            case "$qualification_xsh" in
                /*) ;;
                *) die 'direct-host XSH runtime must be absolute' ;;
            esac
            [ -f "$qualification_xsh" ] && [ -x "$qualification_xsh" ] && [ ! -L "$qualification_xsh" ] ||
                die 'direct-host XSH runtime is not a regular executable'
            # The same cache entry must remain accessible while source reads
            # are denied; reject even a symlinked cache directory below source.
            runtime_parent=$(CDPATH='' cd -- "$(dirname -- "$qualification_xsh")" && pwd -P) ||
                die 'cannot resolve direct-host XSH cache directory'
            qualification_xsh="$runtime_parent/${qualification_xsh##*/}"
            repo_physical=$(pwd -P) || die 'cannot resolve checkout directory'
            case "$qualification_xsh" in
                "$repo_physical/"*) die 'direct-host XSH cache must live outside the checkout' ;;
            esac
            tests/gates/linux/qualification-runtime.sh verify \
                tests/gates/linux/qualification.xsh-runtime.lock "$qualification_xsh" ||
                die 'cannot verify resolved direct-host XSH runtime'
            unset XSH_MODULE_PATH
            ;;
    esac
fi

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
    version=$(awk -F= '$1 == "version" { print $2; exit }' zig)
    host_arch=$(uname -m)
    case "$host_arch" in
        x86_64|amd64) archive="zig-$version-x86_64-unknown-linux-musl.tar.xz" ;;
        aarch64|arm64) archive="zig-$version-aarch64-unknown-linux-musl.tar.xz" ;;
        *) die "unsupported Linux architecture: $host_arch" ;;
    esac
    for file in SHA256SUMS "$archive"; do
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
    cp tests/gates/linux/probe.xsh "$ws/gate-linux/probe.xsh"
    (
        cd "$ws/gate-linux" || exit 1
        "$ws/compiler/zig" build-exe src/main.zig -femit-bin=isolation-consumer
    ) || die 'could not build the Linux isolation consumer'

    zig_line='gate linux: PASS; local peers reachable, egress denied, source hidden, child status propagated'
    socketpair_line='gate linux: PASS; anonymous AF_UNIX socketpair exchanged bytes and closed both peers'
    probe_line='gate linux: PASS; loopback TCP and AF_UNIX work while external TCP is unreachable'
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
            sandbox-exec -p "$profile" env BPOZ_ISOLATED_PROBE=1 "$qualification_xsh" ./probe.xsh >> "$log" 2>&1 || exit 1
        ) || status=$?
        if [ "$status" -ne 0 ]; then
            cat "$log" >&2
            return "$status"
        fi
        check_success_line "$log" "$zig_line" "isolation $label" || return 1
        check_success_line "$log" "$socketpair_line" "isolation $label socketpair" || return 1
        check_success_line "$log" "$probe_line" "isolation $label" || return 1
        check_fresh_cache "$cache" "isolation $label" || return 1
        printf 'gate-linux: isolation %s anonymous AF_UNIX socketpair PASS\n' "$label"
    }

    mkdir -p "$work/cache/isolation-fresh/global" "$work/cache/isolation-fresh/local" \
        "$work/cache/isolation-relocated/global" "$work/cache/isolation-relocated/local"
    run_isolated fresh "$ws" "$work/cache/isolation-fresh" || return 1
    relocated="$work/relocated/isolation"
    mkdir -p "$work/relocated"
    mv "$ws" "$relocated"
    run_isolated relocated "$relocated" "$work/cache/isolation-relocated" || return 1
    check_sentinel || return 1
    printf 'gate-linux: isolation PASS; loopback and AF_UNIX preserved, egress and source reads denied, child status propagated, fresh and relocated caches\n'
}

run_offline_copy() {
    label=$1
    snapshot=$2
    profile=$3
    dir="$work/offline-$label"
    log="$work/offline-$label.log"
    : > "$log"
    mkdir -p "$dir" "$work/cache/offline-$label/global" "$work/cache/offline-$label/local"
    tar -xf "$snapshot" -C "$dir" || die "snapshot extraction failed for $label"
    (
        cd "$dir" || exit 1
        git init -q
        git -c user.email=offline@invalid -c user.name=offline add -A
        git -c user.email=offline@invalid -c user.name=offline commit -qm 'offline snapshot'
    ) || die "could not initialise the $label checkout"
    (cd "$dir" && mkdir -p .work/tmp &&
        TMPDIR="$dir/.work/tmp" "$BPOZ_DRIFT_XSH" scripts/test-zxsh-drift.xsh) ||
        die "Git drift integration failed for $label"
    status=0
    (
        cd "$dir" || exit 1
        PATH="$sentinel:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        export PATH
        ZIG_GLOBAL_CACHE_DIR="$work/cache/offline-$label/global"
        ZIG_LOCAL_CACHE_DIR="$work/cache/offline-$label/local"
        TMPDIR="$dir/.work/tmp"
        export ZIG_GLOBAL_CACHE_DIR ZIG_LOCAL_CACHE_DIR TMPDIR
        unset ZIG_LIB_DIR ZIG_EXE || true
        printf '== offline %s: ./zig version ==\n' "$label" >> "$log"
        sandbox-exec -p "$profile" ./zig version >> "$log" 2>&1 || exit 1
        printf '== offline %s: ./zig build check test-unit-stdx test-component graph --summary all ==\n' "$label" >> "$log"
        sandbox-exec -p "$profile" ./zig build check test-unit-stdx test-component graph --summary all >> "$log" 2>&1 || exit 1
    ) || status=$?
    if [ "$status" -ne 0 ]; then
        cat "$log" >&2
        return "$status"
    fi
    check_fresh_cache "$work/cache/offline-$label" "offline $label" || return 1
    cat "$log"
}

run_offline() {
    selection=${1:-all}
    # Stage and verify the admitted executable outside the isolated checkout.
    if [ ! -f "$work/drift-xsh" ]; then
        cp "$qualification_xsh" "$work/drift-xsh" || die 'could not copy qualification runtime'
        chmod 0555 "$work/drift-xsh" || die 'could not make qualification runtime executable'
    fi
    tests/gates/linux/qualification-runtime.sh verify tests/gates/linux/qualification.xsh-runtime.lock "$work/drift-xsh" || die 'qualification runtime verification failed'
    BPOZ_DRIFT_XSH="$work/drift-xsh"
    export BPOZ_DRIFT_XSH
    unset XSH_MODULE_PATH
    install_shims
    make_sentinel
    profile=$(sandbox_profile)
    snapshot="$work/offline.tar"
    git -C "$repo" archive --format=tar -o "$snapshot" HEAD || die 'git archive failed'
    case "$selection" in
        all)
            run_offline_copy checkout "$snapshot" "$profile" || return 1
            run_offline_copy relocated "$snapshot" "$profile" || return 1
            ;;
        checkout|relocated)
            run_offline_copy "$selection" "$snapshot" "$profile" || return 1
            ;;
        *) die "unknown offline selection: $selection" ;;
    esac
    check_sentinel || return 1
    printf 'gate-linux: offline PASS (%s); committed tree, isolated reads, independent caches\n' "$selection"
}

test_shard_fixed() {
    case "$1" in
        tests-compress) printf '%s\n' test-component ;;
        tests-system) printf '%s\n' test-xsh-contract ;;
        tests-network) printf '%s\n' fuzz-http ;;
        *) return 1 ;;
    esac
}

test_shard_modules() {
    case "$1" in
        tests-compress)
            printf '%s\n' compress extract cpio
            ;;
        tests-system)
            printf '%s\n' sys net patch posix-regex process regex rootfs walk yaml
            ;;
        tests-network)
            printf '%s\n' stdx ssh text toml trust csv datetime digest dirs ini json
            ;;
        *) return 1 ;;
    esac
}

run_test_lanes() {
    shard=${1:-tests}
    printf '== gate-linux: required test and fuzz lanes (%s) ==\n' "$shard"
    fixed_list="$work/test-fixed.txt"
    module_list="$work/modules.txt"
    if [ "$shard" = tests ]; then
        printf '%s\n' test-xsh-contract test-component fuzz-http > "$fixed_list"
        registry="$repo/tests/xsh-contract/registry.tsv"
        modules_raw="$work/modules.raw"
        awk -F '\t' '$6 == "behavior" && $7 == "required" && $3 != "-" { print $3 }' "$registry" > "$modules_raw" || die 'could not read the qualification registry'
        printf '%s\n' stdx >> "$modules_raw"
        sort -u "$modules_raw" > "$module_list" || die 'could not sort the required module set'
    else
        test_shard_fixed "$shard" > "$fixed_list" || die "unknown test shard: $shard"
        test_shard_modules "$shard" > "$module_list" || die "unknown test shard: $shard"
    fi
    [ -s "$module_list" ] || die 'no required contract modules found for the test lanes'
    set --
    while IFS= read -r step; do
        [ -n "$step" ] || continue
        set -- "$@" "$step"
    done < "$fixed_list"
    while IFS= read -r module; do
        [ -n "$module" ] || continue
        set -- "$@" "test-unit-$module"
    done < "$module_list"
    printf 'gate-linux: ./zig build'
    for step in "$@"; do
        printf ' %s' "$step"
    done
    printf '\n'
    lane_log="$work/test-lanes.log"
    receipt="$work/$shard.execution.json"
    receipt_dir="$results_dir/execution"
    mkdir -p "$receipt_dir" || die 'cannot create receipt directory'
    rm -f "$receipt_dir/$shard.json" || die 'cannot clear prior receipt'
    # The build graph and the legacy log are observed on the same invocation.
    # The receipt is only published after every selected run completed.
    receipt_revision=$(git -C "$repo" rev-parse HEAD)
    receipt_target=$(./zig env | awk -F'"' '/^    \.target = / { print $2 }')
    [ -n "$receipt_target" ] || die 'cannot identify qualification target'
    receipt_invocation="${work##*/}:$shard"
    lane_selection=$(IFS=,; printf '%s' "$*")
    status=0
    ./zig build qualification-test-receipt "$@" --summary all \
        "-Dqualification-lanes=$lane_selection" "-Dqualification-receipt=$receipt" \
        "-Dqualification-revision=$receipt_revision" "-Dqualification-target=$receipt_target" \
        "-Dqualification-profile=$shard" "-Dqualification-invocation=$receipt_invocation" \
        > "$lane_log" 2>&1 || status=1
    cat "$lane_log"
    if [ "$status" -eq 0 ]; then
        if [ ! -s "$receipt" ]; then
            printf 'gate-linux: actual execution receipt missing; linux is unqualified\n' >&2
            status=1
        else
            # The scratch receipt is private (0600); the exported evidence is
            # consumed by the non-container CI artifact uploader.
            cp "$receipt" "$receipt_dir/$shard.json" &&
                chmod 0644 "$receipt_dir/$shard.json" || status=1
        fi
    fi
    if rg -Fxq 'sys' "$module_list" &&
        { ! rg -Fq 'sys netlink live: nlctrl=' "$lane_log" ||
            ! rg -Fq 'RTM_GETLINK=ran' "$lane_log"; }; then
        printf 'gate-linux: the live netlink cases did not execute; linux is unqualified\n' >&2
        status=1
    fi
    return "$status"
}

run_profiles() {
    execution=${VERIFY_EXECUTION:-}
    case "$execution" in
        native|emulated) ;;
        *) die 'profiles require VERIFY_EXECUTION=native or VERIFY_EXECUTION=emulated' ;;
    esac
    mkdir -p "$logs_dir" || die 'cannot create the results directory'
    records="$work/records.jsonl"
    : > "$records"

    revision=$(git -C "$repo" rev-parse HEAD)
    compiler=$(./zig version)
    zig_env=$(./zig env)
    target=$(printf '%s\n' "$zig_env" | awk -F'"' '/^    \.target = / { print $2 }')
    [ -n "$target" ] || die 'the bundled compiler did not report a native target'
    if [ "$qualification_admitted" -eq 1 ]; then
        tests/gates/linux/qualification-runtime.sh runtime \
            tests/gates/linux/qualification.xsh-runtime.lock "$qualification_xsh" \
            tests/gates/linux/qualification_identity.xsh
        # Preserve the exact qualified legacy musl ABI marker, not the APK
        # package release string and never the static XSH executable's libc.
        capabilities=$("$qualification_xsh" tests/gates/linux/capabilities.xsh musl 1)
    else
        capabilities=$("$qualification_xsh" tests/gates/linux/direct_host_capabilities.xsh "/proc/$$/exe")
    fi

    record() {
        name=$1
        exec_class=$2
        record_status=$3
        detail=$4
        jaq -n -c -f tests/gates/linux/profile-record.jq \
            --arg name "$name" --arg execution "$exec_class" --arg status "$record_status" \
            --arg detail "$detail" --arg receipt_invocation "${receipt_invocation:-}" >> "$records"
    }

    for name in "$@"; do
        case "$name" in
            isolation|M0|M1|M2|M3|M4|offline|offline-checkout|offline-relocated|tests|tests-compress|tests-system|tests-network) ;;
            *) die "unknown profile: $name" ;;
        esac
    done

    if [ "$execution" = emulated ]; then
        for name in "$@"; do
            record "$name" emulated unavailable 'Rosetta kills every zig invocation; no lane executed'
            printf 'gate-linux: %s UNAVAILABLE; emulated execution has no executed lanes\n' "$name"
        done
    else
        for name in "$@"; do
            printf '== gate-linux: profile %s ==\n' "$name"
            profile_status=0
            receipt_invocation=
            case "$name" in
                isolation) run_isolation > "$logs_dir/$name.log" 2>&1 || profile_status=$? ;;
                M0|M1|M2|M3|M4) run_milestone "$name" > "$logs_dir/$name.log" 2>&1 || profile_status=$? ;;
                offline) run_offline all > "$logs_dir/$name.log" 2>&1 || profile_status=$? ;;
                offline-checkout) run_offline checkout > "$logs_dir/$name.log" 2>&1 || profile_status=$? ;;
                offline-relocated) run_offline relocated > "$logs_dir/$name.log" 2>&1 || profile_status=$? ;;
                tests) run_test_lanes > "$logs_dir/$name.log" 2>&1 || profile_status=$? ;;
                tests-compress|tests-system|tests-network) run_test_lanes "$name" > "$logs_dir/$name.log" 2>&1 || profile_status=$? ;;
                *) die "unknown profile: $name" ;;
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
    printf 'gate-linux: all requested profiles passed\n'
}

all_profiles() {
    run_profiles isolation M0 M1 M2 M3 M4 offline tests
}

case "$mode" in
    M0|M1|M2|M3|M4) run_milestone "$mode" ;;
    isolation) run_isolation ;;
    offline) run_offline ;;
    tests) run_test_lanes ;;
    all) all_profiles ;;
    profiles)
        shift
        run_profiles "$@"
        ;;
esac
