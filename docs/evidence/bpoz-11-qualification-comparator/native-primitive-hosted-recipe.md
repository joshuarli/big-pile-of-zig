# BPOZ-11: two native hosted jobs (proof-only recipe, not executed)

Queue only after the coordinator reserves runner capacity. No permanent
workflow is required. Use two native jobs with the existing `ubuntu-26.04`
(amd64 / x86_64-linux-musl / x86_64-unknown-linux-musl) and
`ubuntu-26.04-arm` (arm64 / aarch64-linux-musl / aarch64-unknown-linux-musl)
matrix from BPOZ `.github/workflows/ci.yml`. Use checkout@v7.0.1 with
persist-credentials false, an exact reviewed candidate SHA, read-only
contents, 30-minute timeout per job, fail-fast false, and upload artifact
@v7.0.2 if always, even on failures. Do not imply cross/emulated runs are native.
Do not actually dispatch this recipe before integration and scheduling.

## Input and tool identity verified by independent read-only retrieval

- BPOZ bundled Zig 0.17.1 via its verified `./zig`. The native QA execution
  image is the existing `qualification` target of
  `tests/peers/ssh/Dockerfile.openssh`, built by
  `scripts/verify-linux-container.sh` (no alternate distro/install path).
  Existing fleet-owned Python 3.15 at `/opt/laputa/cpython/bin/python3.15`
  is used only by the existing vector QA scripts.
- Use a *separate* native fleet Rust container for the test-only oracle. This
  avoids adding Rust or its dependencies to the shipping Zig checkout.
  The already-used `ghcr.io/joshuarli/musl-toolchain@sha256:f088acc11e8573ebee6a0b15c151c1f172ad5dfe902eea0d821830048035b8dd`
  is the pin used by usr's `.github/workflows/usr-hook-release.yml` at
  5f4a34bf622993230945d4f8c2b19cf564b84226. Public OCI index fetched and
  authenticated to that digest. AMD64 child
  e4ae0b7e4187a1421936db0f5a36b0d4948ff3143b9789d8802c23c6a58e73cb,
  ARM64 child 4be28bcac76952f83acb64e6f694afecb92c43a67985e24b60a03af01aba1a2c.
  Exact OCI configs independently retrieved/hashed, respectively
  3001dc2b30b00820ad4ca3958b6a70d832a20ff76f2949e2af1be2ed1a2cddee and
  20c39d3d02984c69f84737ab856f935f7b3340f1457563c5a995570b65347712; both
  declare native Linux and PATH including the musl LLVM suite and
  `/root/.cargo/bin`. The existing usr action proves this image's
  `musl-cargo`/static ELF route is the fleet convention. Actual image
  layer contents and current native invocation on these hosts still need
  verification: fail closed if rustup, cc or verify-static-elf are absent.
- Buildlib's current owned-tool installer does not expose Rust/Cargo as a
  named tool. Do not use it to pretend a Rust binary is pinned. usr's
  documented path is rustup from the committed rust-toolchain.toml and
  pinned musl toolchain image, no third-party toolchain action. The
  Graviola test oracle pins nightly-2026-11-09; the fleet Forge release
  `sources.lock.json` pins the **same** channel manifest. Independently
  fetched and verified:
  `https://static.rust-lang.org/dist/2026-11-09/channel-rust-nightly.toml`
  (923466 bytes, SHA256
  61ad7ceb52dafd0ef49bfe0a379259d2587039e840986021c49df008640e0d23).
  Actual rustc = 1.102.0-nightly, full commit
  5b7b37aefcb5b2fba3c2392bc9065b9e4602d494, same as Forge
  `setup/rustc.commit`. Historical stated 1.99.1 is not this pin.
  Both Rustc/Cargo/std native musl components are marked available.
  Their manifest xz SHA256:
  
| Artifact | AMD64 | ARM64 |
| --- | --- | --- |
| rustc | e36cfb908d79b18bbdf389a4a0cdfa76e8681bd9c7780a5c8b674e6b76a0f75d | fd56ca625431301a1f221ba98e9ca7a95bdf7ca64230ec8316ee85865aed4833 |
| cargo | 4df682002e1f2f58f9e91c6bb7abb4e735f1d5e3a8ca13c2cad3dca4b5334cc5 | 026f727977ef19976608b6b7b3da807fd5da182e1e777acac474fcbc5b5a518c |
| rust-std | 365cba2a2125f2209f0489de27cfb6761f7f95a635206257ebfc8466b3d4c6b7 | 84a0ad1fc2d9fb3ee2491e7615ef633072977cb0e660fb431d81fff1a769d4ac |

The source-bound `tools/qualification/oracle/Cargo.lock` contains only
four registry packages; native path dependency Graviola is checked in.
Use Cargo's own lock/checksum enforcement and fresh cache, then
`--locked --offline` in a container whose network is disabled. Existing
Buildlib `crates.xsh` provides a checksum-addressed unpacker for other
consumers, but no additional Cargo vendor integration is necessary for
this four-crate oracle. Do not re-resolve the lock or use ambient cache
without checking its revision and checksums.

## Exact host step sequence

Set `SOURCE_SHA` to the exact, reviewed current integrated harness candidate
(not necessarily the source-only commit above). `ARCH`, `ZIG_TARGET`,
`RUST_TARGET`, `EXPECTED_UNAME` are the four matrix values described above.
The following is a proposed shell execution, not an observed hosted receipt.
Use isolated artifact and dependency dirs per architecture; retain full
stdout/stderr and exit codes for each step. A failed gate remains failed.
No apt/glibc, no Forge backend substitution, no production release.

```sh
set -euo pipefail
test "$(uname -m)" = "$EXPECTED_UNAME"
test "$(git rev-parse HEAD)" = "$SOURCE_SHA"
test -z "$(git status --porcelain)"
repo=$PWD
out="$RUNNER_TEMP/bpoz-11-receipt-$ARCH"
state="$RUNNER_TEMP/bpoz-11-oracle-$ARCH"
mkdir -p "$out" "$state"
platform="linux/$ARCH"
qa="bpoz-native-primitives:$ARCH-$SOURCE_SHA"
rust='ghcr.io/joshuarli/musl-toolchain@sha256:f088acc11e8573ebee6a0b15c151c1f172ad5dfe902eea0d821830048035b8dd'
tc="nightly-2026-11-09-$RUST_TARGET"
printf '%s\n' "$SOURCE_SHA" "$ARCH" "$ZIG_TARGET" "$RUST_TARGET" > "$out/identity.txt"
curl -fsSL https://static.rust-lang.org/dist/2026-11-09/channel-rust-nightly.toml \
  -o "$out/rust-manifest.toml"
printf '%s  %s\n' 61ad7ceb52dafd0ef49bfe0a379259d2587039e840986021c49df008640e0d23 \
  "$out/rust-manifest.toml" | sha256sum -c -
test "$(wc -c < "$out/rust-manifest.toml")" -eq 923466
docker build --platform "$platform" --target qualification -t "$qa" \
  -f tests/peers/ssh/Dockerfile.openssh tests/peers/ssh
docker pull --platform "$platform" "$rust"
docker image inspect "$qa" "$rust" > "$out/images.json"
sha256sum tools/qualification/oracle/Cargo.lock \
  tools/qualification/graviola/.donor > "$out/oracle-source.sha256"

# Native provider/TLS tests and real vector outputs, offline. Existing QA
# image contains the same pinned Python and native environment as BPOZ CI.
docker run --rm --platform "$platform" --network none \
  -e SOURCE_SHA -e ZIG_TARGET -e EXPECTED_UNAME \
  -v "$repo:/src-ro:ro" -v "$out:/out" "$qa" sh -ec '
    test "$(uname -m)" = "$EXPECTED_UNAME"
    cp -R /src-ro /src; cd /src
    git config --global --add safe.directory /src
    test "$(git rev-parse HEAD)" = "$SOURCE_SHA"
    py=/opt/laputa/cpython/bin/python3.15
    ln -sf "$py" /usr/bin/python3
    export TLS_INTEROP_PYTHON="$py"
    export ZIG_LOCAL_CACHE_DIR=/tmp/zig-local ZIG_GLOBAL_CACHE_DIR=/tmp/zig-global
    ./zig version; ./zig env
    "$py" -B tools/qualification/test_compare.py -v
    ./zig test tools/qualification/src/timing_harness.zig -OReleaseSafe
    ./zig build test-unit-crypto test-unit-tls -Dtarget="$ZIG_TARGET" \
      -Dcrypto=native --summary all
    ./zig build qualification-primitives-bin -Dtarget="$ZIG_TARGET" \
      -Dcrypto=native -Doptimize=ReleaseFast --summary all
    cp zig-out/bin/qualification-primitives /out/
    "$py" tools/qualification/convert_vectors.py vector /out/vectors.txt
    "$py" tools/qualification/convert_vectors.py differential /out/differential.txt
    /out/qualification-primitives vectors /out/vectors.txt /out/vector-results.txt
    "$py" tools/qualification/compare.py vectors /out/vector-results.txt /out/vectors.txt
    /out/qualification-primitives differential /out/differential.txt /out/native-results.txt
  ' 2>&1 | tee "$out/native.log"

# Rustup exact pinned host and crates ONLY during acquisition. This uses
# the fleet-owned native musl image, not a GNU-host Rust compiler.
docker run --rm --platform "$platform" \
  -e RUSTUP_HOME=/state/rustup -e CARGO_HOME=/state/cargo \
  -e RUSTUP_DIST_SERVER=https://static.rust-lang.org \
  -e RUST_TARGET -e EXPECTED_UNAME -e TC="$tc" \
  -v "$repo:/src-ro:ro" -v "$state:/state" "$rust" sh -ec '
    test "$(uname -m)" = "$EXPECTED_UNAME"
    command -v rustup; command -v cc; command -v verify-static-elf
    rustup toolchain install "$TC" --profile minimal --no-self-update \
      --component rust-src --component llvm-tools
    rustup run "$TC" rustc -vV | tee /state/rustc.txt
    grep -Fx "commit-hash: 5b7b37aefcb5b2fba3c2392bc9065b9e4602d494" /state/rustc.txt
    grep -Fx "host: $RUST_TARGET" /state/rustc.txt
    rustup run "$TC" cargo -V
    rustup run "$TC" cargo fetch --locked \
      --manifest-path /src-ro/tools/qualification/oracle/Cargo.toml
    find /state/cargo/registry/cache -type f -name "*.crate" -exec sha256sum {} +
  ' 2>&1 | tee "$out/oracle-acquire.log"

# Compare acquired archives to exact Cargo.lock. No unknown substitution.
grep -F '4e7648175b45a9a48536d676f68d918270699102aa8dab5496df06904c914600' "$out/oracle-acquire.log" | grep -F '/cfg-if-1.0.5.crate'
grep -F '300e883d756b2e4ec94e02791f39b04b522276138852cfc41d9fb7e904106099' "$out/oracle-acquire.log" | grep -F '/getrandom-0.4.3.crate'
grep -F '65cd87c9a6d60536580b316ad985726104730a5151c99845f2490428ef91240a' "$out/oracle-acquire.log" | grep -F '/libc-0.2.191.crate'
grep -F 'f8dcc9c7d52a811697d2151c701e0d08956f92b0e24136cf4cf27b57a6a0d9bf' "$out/oracle-acquire.log" | grep -F '/r-efi-6.0.0.crate'

# Build and execute Graviola's locked oracle with egress actually disabled.
# Use rustup's explicit compiler directly so the image's default nightly or
# Forge compiler cannot silently substitute for the independent LLVM oracle.
docker run --rm --platform "$platform" --network none \
  -e RUSTUP_HOME=/state/rustup -e CARGO_HOME=/state/cargo \
  -e CARGO_NET_OFFLINE=true -e CARGO_TARGET_DIR=/state/target \
  -e RUST_TARGET -e TC="$tc" \
  -v "$repo:/src-ro:ro" -v "$state:/state" -v "$out:/out" "$rust" sh -ec '
    unset RUSTC RUSTC_WRAPPER RUSTC_WORKSPACE_WRAPPER CARGO_ENCODED_RUSTFLAGS
    export RUSTFLAGS="-C target-feature=+crt-static"
    rustup run "$TC" rustc -vV
    rustup run "$TC" cargo build --locked --offline --release \
      --target "$RUST_TARGET" \
      --manifest-path /src-ro/tools/qualification/oracle/Cargo.toml
    oracle="/state/target/$RUST_TARGET/release/bpoz-qualification-oracle"
    verify-static-elf "$oracle"
    verify-static-elf /out/qualification-primitives
    sha256sum "$oracle" /out/qualification-primitives > /out/executables.sha256
    "$oracle" differential /out/differential.txt > /out/graviola-results.txt
  ' 2>&1 | tee "$out/oracle-offline.log"

# Exact corrected comparison and denominator; never use the old comparator.
docker run --rm --platform "$platform" --network none \
  -v "$repo:/src-ro:ro" -v "$out:/out" "$qa" sh -ec '
    py=/opt/laputa/cpython/bin/python3.15
    "$py" /src-ro/tools/qualification/compare.py differential \
      /out/native-results.txt /out/graviola-results.txt /out/differential.txt
    cmp /out/native-results.txt /out/graviola-results.txt
    test "$(wc -l < /out/differential.txt)" -eq 3611
    test "$(wc -l < /out/vector-results.txt)" -eq 5036
    test "$(grep -c " pass$" /out/vector-results.txt)" -eq 4742
    test "$(grep -c " skip " /out/vector-results.txt)" -eq 294
  ' 2>&1 | tee "$out/comparison.log"

# No builds or concurrent benchmarking in this job during timing. The
# corrected sample loop's fixed seed is recorded; repeat in a new process
# with a different iteration count, not as a claim of independent seeds.
docker run --rm --platform "$platform" --network none \
  -v "$out:/out:ro" "$qa" sh -ec '
    /out/qualification-primitives timing 1 512
    /out/qualification-primitives timing 8 512
  ' 2>&1 | tee "$out/timing.log"
sha256sum "$out/"*.txt "$out/"*.log > "$out/results.sha256"
```

Preserve complete native per-test logs: normal crypto/TLS tests must actually
exercise present PQ/AEAD and certificate-bound paths. Native TLS's explicit
test filter includes Ed25519 and ML-DSA socket interoperability; its
dependency-justified omissions remain visible and must not be relabelled
passes. Record actual hardware execution and architecture, each stage result,
all vector skip reasons, manifests, binary linkage, and raw rows. Required
same-input comparison must show actual `agree=3611 disagree=0 total=3611`,
not just matching row indices. On a failure, keep emitted results and stop
promotion; do not edit the independent corpus to achieve agreement.

Require four timing rows for each successful invocation (three actual
fixed-versus-varied-secret rows plus SHA repeatability-only), finite statistics,
matching iterations and 512 samples/class, below-threshold screen and stable
control. Timing under unknown colocated VM load is only an exploratory screen.
A threshold crossing or degenerate stats is a failure/inconclusive result
to characterize, never a proof that a crypto implementation is insecure or
secure; formal dudect and independent security review are still separate.
The prior SHA screen did not vary a secret, previous AEAD timing used identical
keys, and prior differential agreement is invalidated by the comparator bug.

The existing native M3 composition gate remains distinct. No claim about
production readiness follows from this recipe without the actual exact
current Linux receipts, provider scope reconciliation and explicit owner
signoff.
