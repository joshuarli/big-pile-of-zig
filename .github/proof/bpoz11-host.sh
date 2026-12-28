#!/bin/bash
# One-off proof runner. This file lives only on the inert workflow ref.
set -euo pipefail
phase=$1
test "$SOURCE_SHA" = 479b395fc1384c5102c60571e0ad18a6bce42f1c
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
crypto)
  qa crypto 2>&1 | tee "$out/crypto.log"
  # All of these exact source-bound fixtures assert their own record counts.
  for expected in \
    'native ML-KEM facade round-trips both parameter sets' \
    'native ML-KEM matches ACVP FIPS 203 vectors' \
    'native ML-DSA matches ACVP FIPS 204 vectors' \
    'aead: NIST CAVP AES-GCM vectors' \
    'aead: RFC 8439 ChaCha20-Poly1305 vector' \
    'sha2: NIST CAVP SHA-256 vectors' \
    'sha2: NIST CAVP SHA-384 vectors'; do
    test "$(grep -F -- "$expected" "$out/crypto.log" | grep -c '^--- PASS: ')" -eq 1
  done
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
peer)
  # A test-only dependency, not part of the shipped native provider. The
  # pinned musl image has cc, make, rustup, but not Perl. Acquire the exact
  # six architecture-specific APKs independently hashed during review.
  acquire 'https://github.com/openssl/openssl/releases/download/openssl-3.6.5/openssl-3.6.5.tar.gz' \
    openssl-3.6.5.tar.gz a2157c2830efdec3788939b00c9b0638306d3f0bbb76dc4832ee503bb397df98 55078161
  package_base="https://dl-cdn.alpinelinux.org/alpine/v3.24/main/$EXPECTED_UNAME"
  case "$ARCH" in
    amd64)
      acquire "$package_base/perl-5.42.3-r0.apk" perl-5.42.3-r0.apk 6bb4d744425b1689d54feece20bdd51f71508c4d23d1af5f66298f03f8310df7 10175617
      acquire "$package_base/libbz2-1.0.8-r6.apk" libbz2-1.0.8-r6.apk 2737e2b23ed08d4911ee62cd0163b5f4bf0379cacf4dc35b23a00209584c98fd 35467
      acquire "$package_base/zlib-1.4-r0.apk" zlib-1.4-r0.apk 7b05bc778b8b25cd880835b40114182bd4d1581717504d0129c810c0a14291cb 56761
      ;;
    arm64)
      acquire "$package_base/perl-5.42.3-r0.apk" perl-5.42.3-r0.apk 2e0de796c7ec30c2711816c03bc0af6dc4eee141039387c6530ab21375460f7d 10097103
      acquire "$package_base/libbz2-1.0.8-r6.apk" libbz2-1.0.8-r6.apk 28cb76bb6d11d2a55c3061b5fcb2ab84996412a248b2c9fe52bb710d0a2a84e7 34259
      acquire "$package_base/zlib-1.4-r0.apk" zlib-1.4-r0.apk d3e30d012a3445222b0b4a28f1d4d97ce67387f8b48561921111696da174f0de 55056
      ;;
    *) exit 2 ;;
  esac
  # The verified native Zig archive already carries Linux UAPI headers.
  # Mount only those headers, never Zig's libc, into the LLVM-musl peer.
  case "$ARCH" in
    amd64) zig_archive=zig-0.17.1-x86_64-unknown-linux-musl.tar.xz; zig_digest=ad95fc0936d90300fbedd1f58afc65ff58bc1a51b14b15dc5e9354eacf4ad335; uapi_arch=x86-linux-any ;;
    arm64) zig_archive=zig-0.17.1-aarch64-unknown-linux-musl.tar.xz; zig_digest=263b3f16a3625a3dcd676424bfebfe12a6b3ef41dd192a44f520c69cc02b5641; uapi_arch=aarch64-linux-any ;;
    *) exit 2 ;;
  esac
  printf '%s  %s\n' "$zig_digest" "$state/checkout/toolchain/$zig_archive" | sha256sum -c -
  zig_uapi="$state/checkout/.work/toolchain/linux-$EXPECTED_UNAME-$zig_digest/lib/zig/libc/include"
  test -f "$zig_uapi/any-linux-any/linux/mman.h"
  test -f "$zig_uapi/$uapi_arch/asm/mman.h"
  (cd "$zig_uapi"; sha256sum any-linux-any/linux/mman.h "$uapi_arch/asm/mman.h") > "$out/openssl-uapi.sha256"
  docker image inspect "$rust" >/dev/null 2>&1 || docker pull --platform "$platform" "$rust"
  # No package-manager changes on the GitHub host, no glibc and no
  # network access in the disposable peer build. Signature or package
  # admission failure is an explicit TLS peer blocker.
  docker run --rm --pull never --platform "$platform" --network none \
    -e ARCH -e EXPECTED_UNAME -e RUST_TARGET -e UAPI_ARCH="$uapi_arch" \
    -v "$state/inputs:/inputs:ro" -v "$zig_uapi/$uapi_arch:/uapi/$uapi_arch:ro" \
    -v "$zig_uapi/any-linux-any:/uapi/any-linux-any:ro" -v "$out:/out" "$rust" sh -ec '
      test "$(uname -m)" = "$EXPECTED_UNAME"
      apk add --no-network /inputs/perl-5.42.3-r0.apk /inputs/libbz2-1.0.8-r6.apk /inputs/zlib-1.4-r0.apk
      command -v perl; perl -v; command -v make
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
      mkdir /workpeer; cd /workpeer
      tar -xzf /inputs/openssl-3.6.5.tar.gz
      cd openssl-3.6.5
      if [ "$ARCH" = amd64 ]; then target=linux-x86_64; else target=linux-aarch64; fi
      (cd /uapi; sha256sum -c /out/openssl-uapi.sha256)
      uapi_flags="-isystem/uapi/$UAPI_ARCH -isystem/uapi/any-linux-any"
      printf "%s\n" "#include <sys/mman.h>" "#include <linux/mman.h>" "int main(void) { return 0; }" > /tmp/linux-uapi-probe.c
      "$compiler" --target="$RUST_TARGET" $uapi_flags -fsyntax-only /tmp/linux-uapi-probe.c
      CPPFLAGS="$uapi_flags" CC="$compiler" AR=/opt/llvm-musl/bin/llvm-ar RANLIB=/opt/llvm-musl/bin/llvm-ranlib LDFLAGS="-B$crt -L$crt --ld-path=$linker" ./Configure "$target" no-shared no-tests no-docs no-dso no-module no-legacy -static \
        --prefix=/opt/bpoz-peer
      make -j4 build_sw
      verify-static-elf apps/openssl
      cp apps/openssl /out/openssl
      OPENSSL_CONF=/dev/null /out/openssl version -a
      OPENSSL_CONF=/dev/null /out/openssl list -tls-signature-algorithms > /out/openssl-sigalg.txt
      tr ":" "\n" < /out/openssl-sigalg.txt | grep -Fx mldsa65
      sha256sum /out/openssl > /out/openssl.sha256
    ' 2>&1 | tee "$out/openssl-peer.log"
  ;;
tls)
  test -x "$out/openssl"
  qa tls 2>&1 | tee "$out/tls.log"
  for expected in \
    'OpenSSL s_server with Ed25519 interoperates with tls client' \
    'OpenSSL s_server with ML-DSA-65 interoperates with tls client' \
    'OpenSSL s_client interoperates with tls Ed25519 server' \
    'OpenSSL s_client interoperates with tls ML-DSA-65 server' \
    'OpenSSL s_server -Verify accepts a tls ML-DSA-65 client certificate' \
    'OpenSSL s_client presents an ML-DSA-65 client certificate to a tls server'; do
    test "$(grep -F -- "$expected" "$out/tls.log" | grep -c '^--- PASS: ')" -eq 1
  done
  ;;
finish)
  printf '%s\n' 'HELD: isolated quiet native host required for side-channel timing qualification; hosted VM correctness only.' > "$out/timing-status.txt"
  printf '%s\n' 'Run exact artifact with timing 1 512 and timing 8 512 on a quiet native deployment host; preserve all four rows, hardware and binding. No constant-time proof or owner production signoff follows.' >> "$out/timing-status.txt"
  if [ -d "$state/checkout" ]; then
    git -C "$state/checkout" diff --exit-code
    git -C "$state/checkout" status --porcelain > "$out/generated-state.txt"
    test ! -s "$out/generated-state.txt"
  fi
  (cd "$out"; find . -type f ! -name SHA256SUMS.receipt -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS.receipt)
  ;;
*) printf 'unknown proof phase: %s\n' "$phase" >&2; exit 2 ;;
esac
