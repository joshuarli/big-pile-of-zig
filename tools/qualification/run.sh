#!/bin/sh
# Run one native-qualification lane. All builds go through ./zig; the Rust
# oracle is built with cargo only as a test oracle and never linked into tls.
set -eu
cd "$(dirname "$0")/../.."

lane=${1:-all}
# Fail-fast on comparator admission regressions before building providers.
python3 -B tools/qualification/compare.py self-test
work=.work/tmp/qualification
mkdir -p "$work"
export CARGO_TARGET_DIR="$PWD/$work/cargo-target"

./zig build qualification-primitives-bin qualification-handshake-bin \
    -Doptimize="${QUALIFY_OPTIMIZE:-Debug}" >/dev/null

python3 tools/qualification/convert_vectors.py vector "$work/vectors.txt"
python3 tools/qualification/convert_vectors.py differential "$work/differential.txt"

run_vectors() {
    ./zig-out/bin/qualification-primitives vectors "$work/vectors.txt" "$work/vector-results.txt"
    python3 tools/qualification/compare.py vectors "$work/vector-results.txt" "$work/vectors.txt"
}

run_differential() {
    cargo build --locked --quiet --release --manifest-path tools/qualification/oracle/Cargo.toml
    "$CARGO_TARGET_DIR/release/bpoz-qualification-oracle" differential \
        "$work/differential.txt" > "$work/graviola-results.txt"
    ./zig-out/bin/qualification-primitives differential \
        "$work/differential.txt" "$work/native-results.txt"
    python3 tools/qualification/compare.py differential \
        "$work/native-results.txt" "$work/graviola-results.txt" "$work/differential.txt"
}

run_timing() {
    ./zig-out/bin/qualification-primitives timing 1 512
}

run_bench() {
    for op in sha256 aes256_gcm_16b chacha20_poly1305_16b x25519 ed25519_sign mlkem768_keygen mlkem768_encaps; do
        ./zig-out/bin/qualification-primitives bench "$op" 20000
        "$CARGO_TARGET_DIR/release/bpoz-qualification-oracle" bench "$op" 20000
    done
}

run_handshake() {
    ./zig-out/bin/qualification-handshake 64
    "$CARGO_TARGET_DIR/release/bpoz-qualification-oracle" bench tls13-handshake 1
}

case "$lane" in
    vectors) run_vectors ;;
    differential) run_differential ;;
    timing) run_timing ;;
    bench)
        cargo build --locked --quiet --release --manifest-path tools/qualification/oracle/Cargo.toml
        run_bench
        ;;
    handshake)
        cargo build --locked --quiet --release --manifest-path tools/qualification/oracle/Cargo.toml
        run_handshake
        ;;
    all)
        run_vectors
        run_differential
        run_timing
        cargo build --locked --quiet --release --manifest-path tools/qualification/oracle/Cargo.toml
        run_bench
        run_handshake
        ;;
    *) echo "qualification: unknown lane $lane" >&2; exit 2 ;;
esac
