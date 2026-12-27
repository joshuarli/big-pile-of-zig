#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd -P)
mkdir -p "$root/.work/tmp"
work=$(mktemp -d "$root/.work/tmp/zig-launcher.XXXXXX")
cleanup() {
    status=$?
    trap - EXIT INT TERM
    rm -rf "$work"
    if [ "$#" -ne 0 ]; then
        kill -s "$1" "$$"
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'cleanup INT' INT
trap 'cleanup TERM' TERM

launcher_dir="$work/repo"
launcher="$launcher_dir/zig"
prefix="$work/candidate with spaces"
mkdir -p "$launcher_dir/toolchain" "$prefix/bin" "$prefix/lib/zig/std"
cp "$root/zig" "$launcher"
chmod +x "$launcher"
: > "$launcher_dir/toolchain/SHA256SUMS"
printf '%s\n' '// fixture std' > "$prefix/lib/zig/std/std.zig"
cat > "$prefix/bin/zig" <<'EOF'
#!/bin/sh
set -eu
case "$1" in
    version) printf '%s\n' 0.17.1 ;;
    probe)
        test "$ZIG_EXE" = "$ZIG_CANDIDATE_PREFIX/bin/zig"
        test "$ZIG_LIB_DIR" = "$ZIG_CANDIDATE_PREFIX/lib/zig"
        printf '%s\n' "$2"
        ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$prefix/bin/zig"

(
    cd "$prefix"
    sha256sum ./bin/zig ./lib/zig/std/std.zig > "$work/files"
)
LC_ALL=C sort "$work/files" > "$work/sorted"
digest=$(sha256sum "$work/sorted")

export ZIG_CANDIDATE_PREFIX="$prefix"
export ZIG_CANDIDATE_PAYLOAD_SHA256="${digest%% *}"
probe_output=$("$launcher" probe 'two words')
test "$probe_output" = 'two words'

reject() {
    diagnostic=$1
    shift
    if "$@" > "$work/output" 2>&1; then
        printf '%s\n' 'expected the launcher to reject the candidate' >&2
        exit 1
    fi
    output=$(cat "$work/output")
    case "$output" in
        *"$diagnostic"*) ;;
        *) printf '%s\n' "$output" >&2; exit 1 ;;
    esac
}

reject "expected '0.18.0-dev.1+abc'" env ZIG_CANDIDATE_VERSION=0.18.0-dev.1+abc "$launcher" version
reject 'must be an absolute path' env ZIG_CANDIDATE_PREFIX=relative "$launcher" version
reject 'must be a lowercase SHA-256 digest' env ZIG_CANDIDATE_PAYLOAD_SHA256= "$launcher" version
printf '%s\n' '// changed fixture std' >> "$prefix/lib/zig/std/std.zig"
reject 'candidate payload does not match' "$launcher" version
for scratch in "$launcher_dir/.work/toolchain"/.payload.*; do
    test ! -e "$scratch"
done
