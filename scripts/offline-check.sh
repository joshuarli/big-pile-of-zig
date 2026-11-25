#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
repo="$PWD"

work="$repo/.work/tmp/offline"
rm -rf "$work"
mkdir -p "$work/sentinel" "$work/checkout" "$work/relocated" "$work/corrupt" \
    "$work/cache/checkout" "$work/cache/relocated"

rg_exe=$(command -v rg)
tools_bin=$(dirname "$rg_exe")
sentinel="$work/sentinel"
for tool in zig curl wget ssh nc; do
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
        export ZIG_GLOBAL_CACHE_DIR ZIG_LOCAL_CACHE_DIR
        unset ZIG_LIB_DIR ZIG_EXE || true

        # Loopback stays open: stdx's socket decltests bind 127.0.0.1.
        profile='(version 1)(allow network-inbound (local ip "localhost:*"))(deny network-inbound)(allow network-outbound (remote ip "localhost:*"))(deny network-outbound)'
        if [ "$label" = relocated ]; then
            # A relocated build must not reach the original checkout by
            # absolute path. Deny reads of its source, build and toolchain
            # trees while leaving the relocated copy readable.
            for path in libs toolchain scripts tests build build.zig build.zig.zon plan.md provenance.json zig; do
                profile="$profile(deny file-read* (subpath \"$repo/$path\"))"
            done
        fi
        profile="$profile(allow default)"
        run() { sandbox-exec -p "$profile" "$@"; }

        run ./zig version
        run ./zig build check
        run ./zig build test-unit -Dmodule=stdx
        run ./zig build test-component
        run ./zig build graph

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
    Darwin:arm64|Darwin:aarch64) host=darwin-arm64; host_archive=zig-aarch64-macos ;;
    Linux:x86_64|Linux:amd64) host=linux-x86_64; host_archive=zig-x86_64-linux ;;
    Linux:aarch64|Linux:arm64) host=linux-aarch64; host_archive=zig-aarch64-linux ;;
    *) echo "offline-check: unsupported host" >&2; exit 1 ;;
esac
(
    cd "$work/corrupt"
    PATH="$sentinel:$tools_bin:/usr/bin:/bin:/usr/sbin:/sbin"
    export PATH
    version=$(./zig version)
    printf '\n// offline-check payload modification\n' >> ".work/toolchain/$host-$version/lib/std/std.zig"
    if ./zig version > "$work/corrupt.log" 2>&1 || ! rg -Fq 'does not match' "$work/corrupt.log"; then
        echo "offline-check: expected rejection of a modified extracted payload" >&2
        cat "$work/corrupt.log" >&2
        exit 1
    fi
    printf 'corrupt' > "toolchain/$host_archive-$version.tar.xz"
    if ./zig version > "$work/corrupt.log" 2>&1 || ! rg -Fq 'sha256 mismatch' "$work/corrupt.log"; then
        echo "offline-check: expected rejection of a corrupt archive" >&2
        cat "$work/corrupt.log" >&2
        exit 1
    fi
)

echo "offline-check: PASS; committed tree, egress denied, independent caches, relocation isolated, corrupt payload rejected"
