#!/bin/bash
# One-off proof runner. This file lives only on the inert workflow ref.
set -euo pipefail
phase=$1
test "$SOURCE_SHA" = 47148b52fcd4c4e34150871bdd57378ce55ea3cf
test "$(uname -m)" = "$EXPECTED_UNAME"
repo="$GITHUB_WORKSPACE/source"
proof="$GITHUB_WORKSPACE/proof/.github/proof"
out="$GITHUB_WORKSPACE/proof-out/$ARCH"
state="$RUNNER_TEMP/bpoz11-$ARCH"
image="bpoz11-native:$ARCH-$SOURCE_SHA"
platform="linux/$ARCH"
rust="ghcr.io/joshuarli/musl-toolchain@sha256:f088acc11e8573ebee6a0b15c151c1f172ad5dfe902eea0d821830048035b8dd"
tc="nightly-2026-11-09-$RUST_TARGET"
mkdir -p "$out" "$state"

qa() {
  docker run --rm --pull never --platform "$platform" --network none \
    -e SOURCE_SHA -e EXPECTED_UNAME -e ZIG_TARGET -e ARCH \
    -v "$state/checkout:/src" -v "$out:/out" -v "$proof:/proof:ro" \
    -w /src "$image" sh /proof/bpoz11-native.sh "$@"
}

acquire() {
  local url=$1 name=$2 digest=$3 size=$4
  curl -fSL --retry 2 --max-time 180 "$url" -o "$state/inputs/$name"
  test "$(wc -c < "$state/inputs/$name")" -eq "$size"
  printf '%s  %s\n' "$digest" "$state/inputs/$name" | sha256sum -c -
  printf '%s %s %s %s\n' "$name" "$size" "$digest" "$url" >> "$out/acquired-inputs.txt"
}

case "$phase" in
setup)
  test "$(git -C "$repo" rev-parse HEAD)" = "$SOURCE_SHA"
  test "$(git -C "$repo" rev-parse 'HEAD^{tree}')" = b55e8c6a1d47c12d2fe6daa83503dd54bc0b107d
  test -z "$(git -C "$repo" status --porcelain)"
  printf 'source=%s\nworkflow=%s\narch=%s\nzig_target=%s\nrust_target=%s\n' \
    "$SOURCE_SHA" "$GITHUB_SHA" "$ARCH" "$ZIG_TARGET" "$RUST_TARGET" > "$out/identity.txt"
  mkdir "$state/checkout" "$state/inputs"
  cp -a "$repo/." "$state/checkout/"
  cp "$repo/.github/tools.lock.json" "$repo/toolchain/SHA256SUMS" "$out/"
  cd "$repo"
  sha256sum tools/qualification/oracle/Cargo.lock tools/qualification/graviola/.donor \
    libs/crypto/src/fixtures/mlkem_acvp.txtar libs/crypto/src/fixtures/mldsa_acvp.txtar \
    libs/crypto/src/fixtures/aead.txtar libs/crypto/src/fixtures/sha2_cavp.txtar \
    > "$out/fixture-source.sha256"
  docker build --platform "$platform" --target qualification -t "$image" \
    -f tests/peers/ssh/Dockerfile.openssh tests/peers/ssh 2>&1 | tee "$out/qa-image.log"
  docker image inspect "$image" > "$out/qa-image.json"
  qa identity 2>&1 | tee "$out/zig-identity.log"
  ;;
vectors)
  qa vectors 2>&1 | tee "$out/native-vectors.log"
  ;;
rust-acquire)
  docker pull --platform "$platform" "$rust" 2>&1 | tee "$out/rust-image-pull.log"
  docker image inspect "$rust" > "$out/rust-image.json"
  acquire 'https://static.rust-lang.org/dist/2026-11-09/channel-rust-nightly.toml' \
    rust-manifest.toml 61ad7ceb52dafd0ef49bfe0a379259d2587039e840986021c49df008640e0d23 923466
  cp "$state/inputs/rust-manifest.toml" "$out/"
  docker run --rm --platform "$platform" \
    -e RUSTUP_HOME=/state/rustup -e CARGO_HOME=/state/cargo \
    -e RUSTUP_DIST_SERVER=https://static.rust-lang.org \
    -e RUST_TARGET -e EXPECTED_UNAME -e TC="$tc" \
    -v "$repo:/src-ro:ro" -v "$state:/state" "$rust" sh -ec '
      test "$(uname -m)" = "$EXPECTED_UNAME"
      command -v rustup; command -v verify-static-elf
      compiler=/opt/llvm-musl/bin/clang
      test "$(command -v clang)" = "$compiler"
      test "$CC" = "$compiler"
      "$compiler" --version; "$compiler" -dumpmachine | grep -F linux-musl
      cat "$compiler.cfg"
      rustup toolchain install "$TC" --profile minimal --no-self-update --component rust-src --component llvm-tools
      rustup run "$TC" rustc -vV | tee /state/rustc.txt
      grep -Fx "commit-hash: 5b7b37aefcb5b2fba3c2392bc9065b9e4602d494" /state/rustc.txt
      grep -Fx "host: $RUST_TARGET" /state/rustc.txt
      rustup run "$TC" cargo -V
      rustup run "$TC" cargo fetch --locked --manifest-path /src-ro/tools/qualification/oracle/Cargo.toml
      find /state/cargo/registry/cache -type f -name "*.crate" -exec sha256sum {} +
    ' 2>&1 | tee "$out/oracle-acquire.log"
  grep -F '4e7648175b45a9a48536d676f68d918270699102aa8dab5496df06904c914600' "$out/oracle-acquire.log" | grep -F '/cfg-if-1.0.5.crate'
  grep -F '300e883d756b2e4ec94e02791f39b04b522276138852cfc41d9fb7e904106099' "$out/oracle-acquire.log" | grep -F '/getrandom-0.4.3.crate'
  grep -F '65cd87c9a6d60536580b316ad985726104730a5151c99845f2490428ef91240a' "$out/oracle-acquire.log" | grep -F '/libc-0.2.191.crate'
  grep -F 'f8dcc9c7d52a811697d2151c701e0d08956f92b0e24136cf4cf27b57a6a0d9bf' "$out/oracle-acquire.log" | grep -F '/r-efi-6.0.0.crate'
  ;;
oracle)
  test -s "$out/differential.txt"
  docker run --rm --pull never --platform "$platform" --network none \
    -e RUSTUP_HOME=/state/rustup -e CARGO_HOME=/state/cargo \
    -e CARGO_NET_OFFLINE=true -e CARGO_TARGET_DIR=/state/target \
    -e RUST_TARGET -e TC="$tc" \
    -v "$repo:/src-ro:ro" -v "$state:/state" -v "$out:/out" \
    "$rust" sh -ec '
      unset RUSTC RUSTC_WRAPPER RUSTC_WORKSPACE_WRAPPER CARGO_ENCODED_RUSTFLAGS
      compiler=/opt/llvm-musl/bin/clang
      crt="/usr/lib/musl-crt/$RUST_TARGET"
      linker=/opt/mold/bin/mold
      test "$(command -v clang)" = "$compiler"
      test "$CC" = "$compiler"
      test -x "$linker" && test -f "$crt/crtbeginS.o" && test -f /usr/lib/Scrt1.o && test -f /usr/lib/libc.a
      "$compiler" --version; "$compiler" -dumpmachine | grep -F linux-musl
      cat "$compiler.cfg"; "$linker" --version
      sha256sum "$compiler" "$linker" "$crt/crtbeginS.o" /usr/lib/Scrt1.o /usr/lib/libc.a
      printf "%s\n" "int main(void) { return 0; }" > /tmp/musl-link-probe.c
      "$compiler" --target="$RUST_TARGET" "-B$crt" "-L$crt" --ld-path="$linker" -static /tmp/musl-link-probe.c -o /tmp/musl-link-probe
      verify-static-elf /tmp/musl-link-probe
      /tmp/musl-link-probe
      export RUSTFLAGS="-C link-self-contained=no -L native=$crt -L native=/usr/lib -C linker=$compiler -C link-arg=-B$crt -C link-arg=--ld-path=$linker -C target-feature=+crt-static"
      rustup run "$TC" rustc -vV
      rustup run "$TC" cargo test --no-run --locked --offline --release --target "$RUST_TARGET" \
        --manifest-path /src-ro/tools/qualification/oracle/Cargo.toml
      # The pinned Cargo nightly emits the test under its package-specific
      # release/build/.../out directory, not the former release/deps layout.
      test_bin=
      for candidate in "/state/target/$RUST_TARGET/release/build/bpoz-qualification-oracle"/*/out/bpoz_qualification_oracle-*; do
        [ -f "$candidate" ] && [ -x "$candidate" ] || continue
        test ! -L "$candidate"
        hashdir=${candidate%/out/*}
        hashdir=${hashdir##*/}
        case "$hashdir" in ""|*[!0-9a-f]*) exit 2 ;; esac
        test "${candidate##*/}" = "bpoz_qualification_oracle-$hashdir"
        test -z "$test_bin"
        test_bin=$candidate
      done
      test -n "$test_bin"
      verify-static-elf "$test_bin"
      sha256sum "$test_bin" > /out/oracle-boundary-executable.sha256
      "$test_bin" --nocapture > /out/oracle-boundary.log
      cat /out/oracle-boundary.log
      grep -Fx "test tests::hkdf_sha256_accepts_the_last_legal_block ... ok" /out/oracle-boundary.log
      grep -Fx "test tests::hkdf_sha512_accepts_the_last_legal_block ... ok" /out/oracle-boundary.log
      rustup run "$TC" cargo build --locked --offline --release --target "$RUST_TARGET" \
        --manifest-path /src-ro/tools/qualification/oracle/Cargo.toml
      oracle="/state/target/$RUST_TARGET/release/bpoz-qualification-oracle"
      verify-static-elf "$oracle"
      verify-static-elf /out/qualification-primitives
      sha256sum "$oracle" /out/qualification-primitives > /out/executables.sha256
      "$oracle" differential /out/differential.txt > /out/graviola-results.txt
    ' 2>&1 | tee "$out/oracle-offline.log"
  ;;
compare)
  qa compare 2>&1 | tee "$out/comparison.log"
  # Require identical protocol and exact mathematical results to the
  # independently qualified older dual-native proof, not just equal counts.
  (cd "$out"; printf "%s\n" \
    "75a95c25dd56a42ce5d98e93ab42b21a609bd647fbbe5c8b3e8730a06d15497c  differential.txt" \
    "4c590475eb9f4feb29434f8d8d7d74140bfc1b4b539314b4626fd857c558db4c  native-results.txt" \
    "4c590475eb9f4feb29434f8d8d7d74140bfc1b4b539314b4626fd857c558db4c  graviola-results.txt" \
    "1a13adda9c2995f53d75cf01f2d7b1a4ec871f73c47fad675d5ecbe926afc52d  vector-results.txt" \
    | sha256sum -c -) | tee "$out/previous-proof-exact-comparison.log"
  ;;
*) exit 2 ;;
esac
