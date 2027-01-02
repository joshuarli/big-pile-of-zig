#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
repo="$PWD"

work="$repo/.work/tmp/offline"
if [ -z "${BPOZ_DRIFT_XSH:-}" ]; then
    BPOZ_DRIFT_XSH=$(scripts/qualification-xsh.sh --runtime-path)
fi
case "$BPOZ_DRIFT_XSH" in
    "$work"/*) echo 'offline-check: runtime must not be inside the disposable offline directory' >&2; exit 1 ;;
    /*) ;;
    *) echo 'offline-check: BPOZ_DRIFT_XSH must be absolute' >&2; exit 1 ;;
esac
tests/gates/linux/qualification-runtime.sh verify tests/gates/linux/qualification.xsh-runtime.lock "$BPOZ_DRIFT_XSH"
rm -rf "$work"
mkdir -p "$work/sentinel" "$work/checkout" "$work/relocated" "$work/corrupt" \
    "$work/cache/checkout" "$work/cache/relocated"
cp "$BPOZ_DRIFT_XSH" "$work/xsh"
chmod 0555 "$work/xsh"
tests/gates/linux/qualification-runtime.sh verify tests/gates/linux/qualification.xsh-runtime.lock "$work/xsh"
BPOZ_DRIFT_XSH="$work/xsh"
export BPOZ_DRIFT_XSH
unset XSH_MODULE_PATH

rg_exe=$(command -v rg)
python_exe=$(command -v python3)
rg_bin=$(dirname "$rg_exe")
python_bin=$(dirname "$python_exe")
tools_bin="$python_bin:$rg_bin"
pkg_config=$(command -v pkg-config || :)
if [ -n "$pkg_config" ]; then
    pkg_config_bin=$(dirname "$pkg_config")
    tools_bin="$tools_bin:$pkg_config_bin"
fi
sentinel="$work/sentinel"
for tool in zig curl wget ssh nc openssl; do
    cat > "$sentinel/$tool" <<EOF
#!/bin/sh
echo "SENTINEL REACHED: $tool \$*" >> "\$SENTINEL_LOG"
echo "offline-check: external $tool was invoked" >&2
exit 42
EOF
    chmod +x "$sentinel/$tool"
done
export SENTINEL_LOG="$work/sentinel.log"

if ! command -v sandbox-exec >/dev/null 2>&1; then
    echo "offline-check: sandbox-exec is unavailable; refusing to claim an offline gate" >&2
    exit 1
fi

# The checkouts come from the committed tree, not the working directory, so an
# ignored or untracked file on the author's machine cannot satisfy the gate.
snapshot="$work/checkout.tar"
git -C "$repo" archive --format=tar HEAD -o "$snapshot"
tar -xf "$snapshot" -C "$work/checkout"
tar -xf "$snapshot" -C "$work/relocated"
for dir in "$work/checkout" "$work/relocated"; do
    (
        cd "$dir"
        git init -q
        git -c user.email=offline-check@invalid -c user.name=offline-check add -A
        git -c user.email=offline-check@invalid -c user.name=offline-check commit -qm "offline snapshot"
        mkdir -p .work/tmp
        TMPDIR="$dir/.work/tmp" "$BPOZ_DRIFT_XSH" scripts/test-zxsh-drift.xsh
    )
done
tar -xf "$snapshot" -C "$work/corrupt"

run_checkout() {
    dir="$1"
    cache="$2"
    label="$3"
    echo "== offline gate ($label) in $dir =="
    (
        cd "$dir"
        PATH="$sentinel:$tools_bin:/usr/bin:/bin:/usr/sbin:/sbin"
        export PATH
        ZIG_GLOBAL_CACHE_DIR="$cache/global"
        ZIG_LOCAL_CACHE_DIR="$cache/local"
        TMPDIR="$dir/.work/tmp"
        export ZIG_GLOBAL_CACHE_DIR ZIG_LOCAL_CACHE_DIR TMPDIR
        unset ZIG_LIB_DIR ZIG_EXE || true

        # Seatbelt masks setuid, setgid and sticky bits on chmod unless this
        # operation is granted: fchmod returns 0 but the mode reads back
        # without 0o7000. The recorded metadata case needs a real 0o4750.
        profile='(version 1)(allow file-write-setugid)(allow network-inbound (local ip "localhost:*"))(deny network-inbound)(allow network-outbound (remote ip "localhost:*"))(deny network-outbound)'
        profile="$profile"'(allow system-socket (socket-domain AF_UNIX))'
        profile="$profile"'(allow network-bind network-inbound (local unix-socket (subpath (param "CHECKOUT"))))'
        profile="$profile"'(allow network-outbound (remote unix-socket (subpath (param "CHECKOUT"))))'
        if [ "$label" = relocated ]; then
            # A relocated build must not reach the original checkout by
            # absolute path. Deny reads of its source, build and toolchain
            # trees while leaving the relocated copy readable.
            for path in libs tools vendor support toolchain scripts tests build build.zig build.zig.zon provenance.json zig .work/toolchain .zig-cache zig-out; do
                profile="$profile(deny file-read* (subpath \"$repo/$path\"))"
            done
        fi
        profile="$profile(allow default)"
        run() { sandbox-exec -D "CHECKOUT=$dir" -p "$profile" "$@"; }
        lane() {
            printf 'offline-check (%s): running %s\n' "$label" "$*"
            if run "$@"; then
                printf 'offline-check (%s): passed %s\n' "$label" "$*"
            else
                code=$?
                printf 'offline-check (%s): failed (%s) %s\n' "$label" "$code" "$*" >&2
                : > "$work/$label.failed"
            fi
        }

        setuid_probe="$dir/.offline-setugid-probe"
        : > "$setuid_probe"
        if ! run chmod 4750 "$setuid_probe" || ! run test -u "$setuid_probe"; then
            echo "offline-check ($label): UNAVAILABLE; sandbox-exec cannot preserve setuid mode bits: chmod 4750 left test -u false" >&2
            ls -l "$setuid_probe" >&2 || :
            rm -f "$setuid_probe" || :
            exit 1
        fi
        rm -f "$setuid_probe"

        lane ./zig version
        lane ./zig build check
        lane ./zig build test-unit -Dmodule=stdx
        lane ./zig build test-component
        lane ./zig build graph

        if [ "$label" = checkout ]; then
            printf 'offline-check: unavailable test-unit -Dmodule=zio (vendor suite requires public DNS)\n'
            lane ./zig build test-unit-offline
            lane ./zig build test-integration
            lane ./zig build test-e2e
            lane ./zig build lint
            lane ./zig build lint-proof
            lane ./zig build docs
            lane ./zig build fuzz -Dmodule=http
            lane ./zig build export
            lane ./zig build export-check
            printf 'offline-check: unavailable bench -Dmodule=fastmem (requires a Linux host)\n'
        fi

        if [ "$label" = relocated ]; then
            if run cat "$repo/libs/stdx/src/root.zig" >/dev/null 2>&1; then
                echo "offline-check: relocated build can still read the original checkout" >&2
                exit 1
            fi
        fi
    )

    cached_file=$(find "$cache" -type f -print -quit)
    if [ -z "$cached_file" ]; then
        echo "offline-check: $label run did not populate its fresh compiler cache" >&2
        exit 1
    fi
    echo "offline-check: $label used an independent fresh cache"
}

run_checkout "$work/checkout" "$work/cache/checkout" checkout
run_checkout "$work/relocated" "$work/cache/relocated" relocated

if [ -f "$SENTINEL_LOG" ]; then
    echo "offline-check: FAIL; an external tool was reached" >&2
    cat "$SENTINEL_LOG" >&2
    exit 1
fi

echo "== corrupted payload rejection =="
os=$(uname -s)
arch=$(uname -m)
case "$os:$arch" in
    Darwin:arm64|Darwin:aarch64) host=darwin-arm64; triple=aarch64-apple-darwin ;;
    Linux:x86_64|Linux:amd64) host=linux-x86_64; triple=x86_64-unknown-linux-musl ;;
    Linux:aarch64|Linux:arm64) host=linux-aarch64; triple=aarch64-unknown-linux-musl ;;
    *) echo "offline-check: unsupported host" >&2; exit 1 ;;
esac
(
    cd "$work/corrupt"
    PATH="$sentinel:$tools_bin:/usr/bin:/bin:/usr/sbin:/sbin"
    export PATH
    version=$(./zig version)
    archive="zig-$version-$triple.tar.xz"
    digest=$(awk -v name="$archive" '$2 == name { print $1; exit }' toolchain/SHA256SUMS)
    printf '\n// offline-check payload modification\n' >> ".work/toolchain/$host-$digest/lib/zig/std/std.zig"
    if ./zig version > "$work/corrupt.log" 2>&1 || ! rg -Fq 'does not match' "$work/corrupt.log"; then
        echo "offline-check: expected rejection of a modified extracted payload" >&2
        cat "$work/corrupt.log" >&2
        exit 1
    fi
    printf 'corrupt' > "toolchain/$archive"
    if ./zig version > "$work/corrupt.log" 2>&1 || ! rg -Fq 'sha256 mismatch' "$work/corrupt.log"; then
        echo "offline-check: expected rejection of a corrupt archive" >&2
        cat "$work/corrupt.log" >&2
        exit 1
    fi
)

if [ -f "$work/checkout.failed" ] || [ -f "$work/relocated.failed" ]; then
    echo "offline-check: one or more sandboxed lanes failed" >&2
    exit 1
fi

echo "offline-check: PASS; committed tree, egress denied, independent caches, relocation isolated, corrupt payload rejected"
