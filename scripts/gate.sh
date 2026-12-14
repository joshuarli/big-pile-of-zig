#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
repo="$PWD"

milestone=${1:-}
case "$milestone" in
    M0|M1|M2|M3|M4|Z0) ;;
    *)
        echo "gate: expected a known milestone (M0, M1, M2, M3, M4, Z0), got '${milestone:-<none>}'" >&2
        exit 2
        ;;
esac
if [ "$#" -ne 1 ]; then
    echo "gate: usage: scripts/gate.sh M0|M1|M2|M3|M4|Z0" >&2
    exit 2
fi

consumers=
packages=
case "$milestone" in
    M0)
        consumers="h2-tls"
        packages="http stdx tls crypto zio"
        ;;
    M1)
        consumers="fs-tool supervisor transformer"
        packages="csv json process rootfs yaml zio"
        ;;
    M2)
        consumers="unpacker"
        packages="archive compress extract fastmem rootfs zio"
        ;;
    M3)
        consumers="downloader"
        packages="archive compress digest extract fastmem http net rootfs stdx tls crypto trust zio"
        TLS_INTEROP_PYTHON=$(command -v "${TLS_INTEROP_PYTHON:-python3.15}") || {
            echo 'gate M3: Rustls Python 3.15 is required' >&2
            exit 2
        }
        export TLS_INTEROP_PYTHON
        ;;
    M4)
        consumers="remote-runner"
        packages="ssh zio"
        ;;
    Z0)
        # The product is zxsh itself, built from its exported closure.
        consumers="zxsh"
        packages="archive compress cpio csv datetime digest fastmem http ini json net patch posix-regex process regex rootfs sqlite sqlite3 ssh stdx sys text tls crypto trust walk yaml toml zio zxsh"
        ;;
esac

success_line_for() {
    case "$milestone:$1" in
        M0:h2-tls)
            printf '%s' 'gate M0: PASS; h2 over TLS via exported tls, http and zio'
            ;;
        M1:fs-tool)
            printf '%s' 'gate M1: PASS; rooted copy with raw names links xattrs sparse files and recovery'
            ;;
        M1:supervisor)
            printf '%s' 'gate M1: PASS; supervised pipeline with concurrent output signals races and descriptor pressure'
            ;;
        M1:transformer)
            printf '%s' 'gate M1: PASS; streaming JSON Lines CSV and YAML with backpressure and early close'
            ;;
        M2:unpacker)
            printf '%s' 'gate M2: PASS; exported gzip zstd xz and bzip2 decompression archive listing and verified rooted extraction'
            ;;
        M3:downloader)
            printf '%s' 'gate M3: PASS; pooled h2 TLS 1.2 and 1.3 downloads with trust admission DNS deadlines hash verification decompression and rooted extraction'
            ;;
        M4:remote-runner)
            printf '%s' 'gate M4: PASS; strict host checks authentication rekey flow-control stalls and uncertain execution'
            ;;
        Z0:zxsh)
            printf '%s' 'gate Z0: PASS; exported zxsh checked verified and ran a script 42'
            ;;
        *)
            echo "gate: no success line for $milestone/$1" >&2
            return 1
            ;;
    esac
}

work=$(mktemp -d "${TMPDIR:-/tmp}/bpoz-gate-$milestone.XXXXXX")
child_pid=
docker_bin=
peer_container=
peer_port=
keys="$work/keys"
remove_work() {
    if ! rm -rf "$work"; then
        echo "gate: could not remove $work" >&2
        return 1
    fi
}
cleanup_peer() {
    if [ -n "$peer_container" ]; then
        "$docker_bin" rm -f "$peer_container" >/dev/null 2>&1 || :
        peer_container=
    fi
}
cleanup() {
    status=$?
    trap - EXIT INT TERM HUP QUIT
    cd "$repo" 2>/dev/null || :
    cleanup_peer
    if ! remove_work; then
        if [ "$status" -eq 0 ]; then
            status=1
        fi
    fi
    exit "$status"
}
signal_cleanup() {
    signal=$1
    echo "gate: interrupted by $signal" >&2
    trap - EXIT INT TERM HUP QUIT
    cd "$repo" 2>/dev/null || :
    if [ -n "$child_pid" ]; then
        kill -s "$signal" "$child_pid" 2>/dev/null || :
        wait "$child_pid" 2>/dev/null || :
        child_pid=
    fi
    cleanup_peer
    remove_work || :
    trap - "$signal"
    kill -s "$signal" "$$"
}
trap cleanup EXIT
trap 'signal_cleanup HUP' HUP
trap 'signal_cleanup INT' INT
trap 'signal_cleanup TERM' TERM
trap 'signal_cleanup QUIT' QUIT
case "$work/" in
    "$repo/"*)
        echo "gate: workspace must live outside the checkout: $work" >&2
        exit 1
        ;;
esac
run_child() {
    (
        trap - INT TERM HUP QUIT
        exec "$@"
    ) &
    child_pid=$!
    if wait "$child_pid"; then
        status=0
    else
        status=$?
    fi
    child_pid=
    return "$status"
}
mkdir -p "$work/snapshot"

version=$(awk -F= '$1 == "version" { print $2; exit }' zig)
os=$(uname -s)
arch=$(uname -m)
case "$os:$arch" in
    Darwin:arm64|Darwin:aarch64) archive="zig-$version-aarch64-apple-darwin.tar.xz" ;;
    Linux:x86_64|Linux:amd64) archive="zig-$version-x86_64-unknown-linux-musl.tar.xz" ;;
    Linux:aarch64|Linux:arm64) archive="zig-$version-aarch64-unknown-linux-musl.tar.xz" ;;
    *) echo "gate: unsupported host: $os $arch" >&2; exit 1 ;;
esac

if ! git -C "$repo" rev-parse --verify HEAD >/dev/null 2>&1; then
    echo "gate: requires a Git checkout with a valid HEAD" >&2
    exit 1
fi
snapshot="$work/snapshot"
snapshot_archive="$work/snapshot.tar"
set -- libs vendor/zio scripts/export.py zig \
    toolchain/SHA256SUMS "toolchain/$archive"
if [ "$milestone" != Z0 ]; then
    set -- "$@" "tests/gates/$milestone"
fi
if [ "$milestone" = M4 ]; then
    set -- "$@" tests/peers/ssh
fi
if [ "$milestone" = Z0 ]; then
    set -- "$@" apps vendor/sqlite3
fi
if ! run_child git -C "$repo" archive --format=tar -o "$snapshot_archive" HEAD -- "$@"; then
    echo "gate: git archive failed" >&2
    exit 1
fi
if ! run_child tar -xf "$snapshot_archive" -C "$snapshot"; then
    echo "gate: snapshot extraction failed" >&2
    exit 1
fi
rm "$snapshot_archive"
for consumer in $consumers; do
    [ "$milestone" = Z0 ] && continue
    if [ ! -f "$snapshot/tests/gates/$milestone/$consumer/src/main.zig" ]; then
        echo "gate: milestone $milestone has no $consumer consumer in the committed tree" >&2
        exit 1
    fi
done

run_child python3 "$snapshot/scripts/export.py"
cp -R "$snapshot/zig-out/export" "$work/first-export"
run_child python3 "$snapshot/scripts/export.py"
diff -r "$work/first-export" "$snapshot/zig-out/export"
rm -rf "$work/first-export"

ws="$work/workspace"
mkdir -p "$ws/packages" "$ws/compiler/toolchain" "$work/cache/first" "$work/cache/relocated"
for pkg in $packages; do
    cp -R "$snapshot/zig-out/export/$pkg" "$ws/packages/$pkg"
    source_dir="$snapshot/libs/$pkg"
    [ -d "$source_dir" ] || source_dir="$snapshot/vendor/$pkg"
    [ -d "$source_dir" ] || source_dir="$snapshot/apps/$pkg"
    if ! cmp -s "$source_dir/build.zig" "$ws/packages/$pkg/build.zig"; then
        echo "gate: exported $pkg build.zig differs from the committed source" >&2
        exit 1
    fi
    if [ -e "$ws/packages/$pkg/.development" ]; then
        echo "gate: exported $pkg carries a development marker" >&2
        exit 1
    fi
done
for absent in shakedown testingx; do
    if [ -e "$ws/packages/$absent" ]; then
        echo "gate: development package $absent is present in the consumer workspace" >&2
        exit 1
    fi
done
if [ "$milestone" = M2 ] || [ "$milestone" = M3 ]; then
    for input in donor/aegis/src/root.zig donor/aegis/LICENSE; do
        if [ ! -f "$ws/packages/compress/$input" ]; then
            echo "gate: exported compress is missing production input $input" >&2
            exit 1
        fi
    done
fi
if [ "$milestone" != Z0 ]; then
    for consumer in $consumers; do
        cp -R "$snapshot/tests/gates/$milestone/$consumer" "$ws/$consumer"
    done
fi
if [ "$milestone" = M3 ]; then
    cp "$snapshot/libs/tls/src/tls12/interop_peer.py" "$ws/downloader/src/interop_peer.py"
fi
smoke="$work/smoke.xsh"
cat > "$smoke" <<'XSH'
pure triple(n: Int) -> Int {
  return n * 3
}
run true
let rows = "{\"answer\":42}" |> json.lines()
let answer = json.get(rows[0], ["answer"])?
assert answer == 42
assert rx"^(a)?(b)$".captures("b") == ["b", "", "b"]
print "gate Z0: PASS; exported zxsh checked verified and ran a script" ${triple(14)}
XSH
cp "$snapshot/zig" "$ws/compiler/zig"
chmod +x "$ws/compiler/zig"
for file in SHA256SUMS "$archive"; do
    cp "$snapshot/toolchain/$file" "$ws/compiler/toolchain/$file"
done

if ! command -v sandbox-exec >/dev/null 2>&1; then
    printf 'gate %s: UNAVAILABLE; sandbox-exec is absent, so this host cannot enforce the macOS-only network isolation\n' "$milestone" >&2
    exit 1
fi
sentinel="$work/sentinel"
mkdir -p "$sentinel"
for tool in curl wget ssh nc openssl; do
    cat > "$sentinel/$tool" <<EOF
#!/bin/sh
echo "SENTINEL REACHED: $tool \$*" >> "\$SENTINEL_LOG"
echo "gate: external $tool was invoked" >&2
exit 42
EOF
    chmod +x "$sentinel/$tool"
done
SENTINEL_LOG="$work/sentinel.log"
export SENTINEL_LOG

setup_peer() {
    docker_bin=$(command -v docker || :)
    if [ -z "$docker_bin" ]; then
        printf 'gate %s: UNAVAILABLE; docker is absent, so the pinned OpenSSH peer cannot start\n' "$milestone" >&2
        exit 1
    fi
    if ! run_child "$docker_bin" info >/dev/null 2>&1; then
        printf 'gate %s: UNAVAILABLE; the docker daemon is not reachable\n' "$milestone" >&2
        exit 1
    fi
    image=bpoz71-openssh:10.2p1-libressl4.2.3-minimal
    if ! run_child "$docker_bin" image inspect "$image" >/dev/null 2>&1; then
        if ! run_child "$docker_bin" build -f "$snapshot/tests/peers/ssh/Dockerfile.openssh" \
            -t "$image" "$snapshot/tests/peers/ssh" > "$work/peer-build.log" 2>&1; then
            cat "$work/peer-build.log" >&2
            echo "gate: could not build the pinned OpenSSH image" >&2
            exit 1
        fi
    fi

    mkdir -p "$keys"
    for key in host_ed25519 user_ed25519; do
        if ! run_child "$docker_bin" run --rm --entrypoint ssh-keygen \
            -v "$keys:/keys" "$image" -q -t ed25519 -N '' -f "/keys/$key" > "$work/keygen-$key.log" 2>&1; then
            cat "$work/keygen-$key.log" >&2
            echo "gate: could not generate the $key fixture" >&2
            exit 1
        fi
    done
    cp "$keys/user_ed25519.pub" "$keys/authorized_keys"
    cat > "$keys/sshd_config" <<'CONFIG'
Port 22
ListenAddress 0.0.0.0
HostKey /keys/host_ed25519
AuthorizedKeysFile /keys/authorized_keys
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin yes
StrictModes no
LogLevel ERROR
PrintMotd no
KexAlgorithms mlkem768x25519-sha256,curve25519-sha256
HostKeyAlgorithms ssh-ed25519
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com
CONFIG

    peer_container="bpoz-gate-$milestone-$$"
    if ! run_child "$docker_bin" run -d --rm --name "$peer_container" -p 127.0.0.1::22 \
        -v "$keys:/keys:ro" -v "$keys/sshd_config:/etc/ssh/sshd_config:ro" \
        "$image" > "$work/peer-start.log" 2>&1; then
        cat "$work/peer-start.log" >&2
        echo "gate: could not start the pinned OpenSSH peer" >&2
        exit 1
    fi
    attempt=0
    while [ "$attempt" -lt 40 ]; do
        peer_port=$("$docker_bin" port "$peer_container" 22/tcp | awk -F: 'NF > 0 { print $NF; exit }')
        if [ -n "$peer_port" ]; then break; fi
        attempt=$((attempt + 1))
        sleep 1
    done
    if [ -z "$peer_port" ]; then
        echo "gate: the pinned OpenSSH peer never reported a port" >&2
        exit 1
    fi
    printf 'gate %s: pinned OpenSSH peer listening on 127.0.0.1:%s\n' "$milestone" "$peer_port"
}
if [ "$milestone" = M4 ]; then
    setup_peer
fi

unset ZIG_LIB_DIR ZIG_EXE ZIG_LOCAL_PKG_DIR || true

run_gate() {
    dir=$1
    cache=$2
    label=$3
    previous_dir=$PWD
    previous_path=$PATH
    printf '== gate %s (%s) ==\n' "$milestone" "$label"
    PATH="$sentinel:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    export PATH
    ZIG_GLOBAL_CACHE_DIR="$cache/global"
    ZIG_LOCAL_CACHE_DIR="$cache/local"
    export ZIG_GLOBAL_CACHE_DIR ZIG_LOCAL_CACHE_DIR
    if [ "$milestone" = M4 ]; then
        BPOZ_M4_PEER_HOST=127.0.0.1
        BPOZ_M4_PEER_PORT=$peer_port
        BPOZ_M4_USER=root
        BPOZ_M4_KEY="$keys/user_ed25519"
        BPOZ_M4_HOST_KEY="$keys/host_ed25519.pub"
        export BPOZ_M4_PEER_HOST BPOZ_M4_PEER_PORT BPOZ_M4_USER BPOZ_M4_KEY BPOZ_M4_HOST_KEY
    fi

    profile='(version 1)(allow network-inbound (local ip "localhost:*"))(deny network-inbound)(allow network-outbound (remote ip "localhost:*"))(deny network-outbound)'
    profile="$profile"'(allow system-socket (socket-domain AF_UNIX))'
    for path in apps libs vendor scripts tests toolchain build build.zig build.zig.zon provenance.json zig .work/toolchain .zig-cache zig-out; do
        profile="$profile(deny file-read* (subpath \"$repo/$path\"))"
    done
    profile="$profile(deny file-read* (subpath \"$snapshot\"))"
    profile="$profile(allow default)"
    for consumer in $consumers; do
        log="$work/$label-$consumer.log"
        if [ "$milestone" = Z0 ]; then
            cd "$dir/packages/zxsh" || exit 1
            if ! run_child sandbox-exec -p "$profile" "$dir/compiler/zig" build > "$log.build" 2>&1; then
                cat "$log.build" >&2
                echo "gate: $label zxsh build failed" >&2
                exit 1
            fi
            set -- ./zig-out/bin/zxsh "$smoke"
        else
            cd "$dir/$consumer" || exit 1
            set -- "$dir/compiler/zig" build run
        fi
        if [ "$milestone" = M4 ]; then
            set -- "$@" -Doptimize=ReleaseSafe
        fi
        if run_child sandbox-exec -p "$profile" "$@" > "$log" 2>&1; then
            cd "$previous_dir" || exit 1
            PATH=$previous_path
            export PATH
            cat "$log"
        else
            status=$?
            cd "$previous_dir" || exit 1
            PATH=$previous_path
            export PATH
            cat "$log" >&2
            echo "gate: $label $consumer consumer failed" >&2
            exit "$status"
        fi
        line=$(success_line_for "$consumer")
        hits=$(rg -F -c "$line" "$log" || :)
        if [ "$hits" != 1 ]; then
            echo "gate: $label $consumer success-line count is '$hits', expected 1" >&2
            cat "$log" >&2
            exit 1
        fi
    done
    cached_file=$(find "$cache" -type f -print -quit)
    if [ -z "$cached_file" ]; then
        echo "gate: $label run did not populate its fresh compiler cache" >&2
        exit 1
    fi
    printf 'gate %s: %s passed with an independent cache\n' "$milestone" "$label"
}

run_gate "$ws" "$work/cache/first" fresh

relocated="$work/relocated/workspace"
mkdir -p "$work/relocated"
mv "$ws" "$relocated"
run_gate "$relocated" "$work/cache/relocated" relocated

if [ -f "$SENTINEL_LOG" ]; then
    echo "gate: FAIL; an external tool was reached" >&2
    cat "$SENTINEL_LOG" >&2
    exit 1
fi

printf 'gate %s: PASS; fresh and relocated consumers, egress denied, independent empty caches\n' "$milestone"
