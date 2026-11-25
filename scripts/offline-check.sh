#!/bin/sh
# Checkout-level self-containment proof for plan.md §11.
set -eu
cd "$(dirname "$0")/.."
repo="$PWD"

checkout="$repo/.work/checkout/fresh"
relocated="$repo/.work/checkout/relocated"
cache="$repo/.work/tmp/offline-cache"
sentinel="$repo/.work/tmp/sentinel"
rm -rf "$checkout" "$relocated" "$cache" "$sentinel"
mkdir -p "$checkout" "$relocated" "$cache/bin" "$sentinel"

cat > "$sentinel/zig" <<'EOF'
#!/bin/sh
echo "SENTINEL REACHED: $*" >> "$SENTINEL_LOG"
echo "offline-check: external zig was invoked" >&2
exit 42
EOF
chmod +x "$sentinel/zig"
export SENTINEL_LOG="$sentinel/touched.log"

# Fresh checkout: tracked-style content only, no caches, no extracted toolchain.
(cd "$repo" && tar -cf - --exclude=.git --exclude=.work --exclude=.zig-cache --exclude=zig-out .) |
    (cd "$checkout" && tar -xf -)

run_checkout() {
    dir="$1"
    echo "== offline gate in $dir =="
    (
        cd "$dir"
        PATH="$sentinel:/usr/bin:/bin"
        export PATH
        ZIG_GLOBAL_CACHE_DIR="$cache/global"
        ZIG_LOCAL_CACHE_DIR="$cache/local"
        export ZIG_GLOBAL_CACHE_DIR ZIG_LOCAL_CACHE_DIR
        unset ZIG_LIB_DIR ZIG_EXE || true
        ./zig version
        ./zig build check
        ./zig build test-unit -Dmodule=stdx
        ./zig build test-component
        ./zig build graph
    )
}

run_checkout "$checkout"

echo "== relocated checkout =="
rm -rf "$relocated"
cp -R "$checkout" "$relocated"
run_checkout "$relocated"

if [ -f "$SENTINEL_LOG" ]; then
    echo "offline-check: FAIL; external compiler was reached" >&2
    cat "$SENTINEL_LOG" >&2
    exit 1
fi

echo "== corrupted payload rejection =="
cp -R "$checkout" "$repo/.work/checkout/corrupt"
case "$(uname -s):$(uname -m)" in
    Darwin:arm64) host_archive=zig-aarch64-macos-0.17.1.tar.xz ;;
    Linux:x86_64) host_archive=zig-x86_64-linux-0.17.1.tar.xz ;;
    Linux:aarch64) host_archive=zig-aarch64-linux-0.17.1.tar.xz ;;
    *) echo "offline-check: unsupported host" >&2; exit 1 ;;
esac
archive="$repo/.work/checkout/corrupt/toolchain/$host_archive"
printf 'corrupt' > "$archive"
(
    cd "$repo/.work/checkout/corrupt"
    PATH="$sentinel:/usr/bin:/bin"
    export PATH
    if ./zig version > /dev/null 2>&1; then
        echo "offline-check: corrupt archive was accepted" >&2
        exit 1
    fi
)

echo "offline-check: PASS; no external compiler reached, relocation works, corrupt payload rejected"
