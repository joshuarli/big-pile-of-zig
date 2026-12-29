# Native crypto qualification evidence (BPOZ-11)

> **Qualification erratum (2026-12-28):** The historical differential
> comparator ignored the actual second-field result emitted by both
> drivers, so the reported 3,611 agreements below are not validated
> agreement evidence. They establish only the expected row denominator.
> The timing harness also did not vary the AEAD secret between classes
> and did not execute its reported iteration count. See the [current
> native qualification plan](../../docs/evidence/bpoz-11-native-qualification-plan.md)
> for corrected gates. The dated Rust pin's independently checked
> manifest identifies rustc 1.102.0-nightly (5b7b37aef), unlike the version
> string in the historical receipt. Do not reinterpret these historical
> results as exact-current qualification or production sign-off.

## Current native Linux correctness proof (2026-12-28)

The historical macOS-only measurements below remain historical. The
actual corrected test-only harness on frozen main 0c0ffc27 (tested
source 479b395fc1384c5102c60571e0ad18a6bce42f1c) passed both native
Linux AMD64 and ARM64 jobs of run 52244554668. Strict independent
Graviola values 3611/3611 on each architecture, two actual HKDF
boundary tests, native provider/ACVP/CAVP and vector controls, and
pinned static-musl OpenSSL3.6.5 native peer qualification passed.
The four raw protocol/result/verdict files are byte-identical across
architectures and previous qualified source, independently verified
from the original artifacts. Explicit skips remain skips. No native
provider or product pin changed.

See [current native qualification plan](../../docs/evidence/bpoz-11-native-qualification-plan.md)
for exact counts, immutable commit/receipt identity, skip limits, and
raw archive. The corrected timing helper controls passed. A single bounded hosted
timing diagnostic (run52248852218) subsequently recorded all 80 raw
threshold summaries and 32 same-arm repeatability controls passing,
but only 6/20 attempts met the predeclared guest admission bounds and
none at eight iterations; 14 failed the involuntary-context-switch
limit. Both hosted jobs correctly held, with every attempt archived;
no retry or subset acceptance. A genuinely quiet physical deployment
host remains required. **This is technical correctness evidence,
not owner production approval, a constant-time proof, a formal dudect
run, or an independent third-party security audit.** Owner production
sign-off remains held.

## Historical measurements

This file records measured technical evidence for the pure-Zig native crypto
backend. It is not a production-readiness approval, a release note, or an
owner sign-off. `PRODUCTION_READINESS.md` remains the tls readiness spine and
is owned by the TLS 1.2 lane; this file records only the native-qualification
lane's measurements and their limits.

Claims bind to the commits that produced them. The evidence below was recorded
on branch `bpoz-11-native-qualification` at commit `59e03122` and its parent
import commits `e5fa2b0d`, `f6a9a4d8`, `2ce0f282`.

## Backend identities and host

| Item | Identity |
| --- | --- |
| Production candidate | `tls` `native` backend: `std.crypto` primitives plus in-tree `crypto/backend_native.zig`, `aes_gcm_native.zig`, `ecdsa.zig`, `sha2.zig`, `CertificateParser.zig` |
| Root default | `-Dcrypto=native`; libcrypto-family backends are test oracles and are refused by the root build in a release profile |
| Differential oracle | `laputa-systems/graviola` at `6c519493cbb3289f2d9421afaa1f990f727eea01`, imported under `tools/qualification/graviola`, 289 tracked source/manifest/license files, 5.9 MiB; no Cargo output in the snapshot |
| Oracle toolchain | rustc 1.99.1 (pinned `nightly-2026-11-09` in the donor), cargo 1.99.1; oracle crate `tools/qualification/oracle` |
| Zig | bundled 0.17.1 via `./zig` for every Zig build and test |
| Host | macOS arm64, Darwin 27.2.0, Apple silicon, native execution (no Rosetta) |
| Benchmark build | `-Doptimize=ReleaseFast` for both native binaries; graviola oracle built with `cargo build --release` (`lto = "thin"`, `codegen-units = 1`) |

The oracle is a test-only tool: no graviola or Rust code is linked into any
shipped package. Cargo output is confined to
`.work/tmp/qualification/cargo-target`, and the donor snapshot has a local
`/target/` ignore rule.

## Vector replay: Wycheproof and CAVP

Command: `./zig build qualification-vectors` (exit 0). The converter
`python3 tools/qualification/convert_vectors.py vector ...` produced 5,036
records. Result:

**4,742 pass, 0 fail, 294 skip, 5,036 total.**

| Primitive | Source | Pass | Fail | Skip |
| --- | --- | ---: | ---: | ---: |
| X25519 | `x25519_test.json` | 264 | 0 | 254 |
| P-256 ECDH | `ecdh_secp256r1_ecpoint_test.json` | 354 | 0 | 1 |
| P-384 ECDH | `ecdh_secp384r1_ecpoint_test.json` | 789 | 0 | 1 |
| ECDSA P-256/SHA-256 | `ecdsa_secp256r1_sha256_test.json` | 484 | 0 | 0 |
| ECDSA P-384/SHA-384 | `ecdsa_secp384r1_sha384_test.json` | 504 | 0 | 0 |
| Ed25519 | `ed25519_test.json` | 181 | 0 | 29 |
| RSA PKCS#1 v1.5 verify | 2048/SHA-256, 3072/SHA-384, 4096/SHA-512 | 774 | 0 | 3 |
| RSA-PSS verify | 2048/SHA-256, 3072/SHA-256, 4096/SHA-384 (MGF1 hash equals message hash, salt length equals digest) | 357 | 0 | 0 |
| AES-GCM | `aes_gcm_test.json`, 96-bit IV, 128- and 256-bit keys | 133 | 0 | 0 |
| ChaCha20-Poly1305 | `chacha20_poly1305_test.json`, 96-bit IV | 316 | 0 | 0 |
| HKDF | `hkdf_sha256_test.json`, `hkdf_sha512_test.json` | 163 | 0 | 6 |
| ML-KEM-768 keygen from seed | `mlkem_768_keygen_seed_test.json` | 100 | 0 | 0 |
| SHA-256/384/512 | CAVS 11.0 `SHA*ShortMsg.rsp` | 323 | 0 | 0 |

Skip breakdown, never counted as passes: 254 X25519 `acceptable` twist cases,
29 Ed25519 `acceptable` encodings, one `acceptable` case each for P-256,
P-384, and the three RSA PKCS#1 files, and six HKDF cases with a size beyond
RFC 5869's 255-block limit. Wycheproof has no SHA-2 file, so SHA-2 uses CAVP
short-message vectors instead; the CAVP files have LF line endings normalized
from the source repository. Vectors are under `tests/qualification/vectors/`;
the conversion records source file and case id on each line.

Limitations: the AEAD replay exercises 96-bit IVs only, which is the TLS
record contract. Wycheproof publishes ML-KEM component vectors, not TLS hybrid
key shares, so ML-KEM-768 here is component keygen evidence; the hybrid
construction is covered by the differential and the in-memory handshake below.
Wycheproof's `acceptable` results are not upgraded to passes.

## Differential against graviola

Command: `./zig build qualification-differential` (exit 0). The same corpus
with expectations removed produced 3,611 records (RSA cases excluded because
the oracle does not implement them). Each record was computed by the native
backend and by the pinned graviola oracle.

**3,611 agree, 0 disagree, 3,611 total.**

Operations compared: X25519, P-256 and P-384 ECDH; ECDSA P-256/P-384 ASN.1
verification; Ed25519 verification; AES-128/256-GCM and ChaCha20-Poly1305
decryption; HKDF-SHA256/512; SHA-256/384/512; ML-KEM-768 key generation from
seed. Results are compared as exact lowercase hex or a common `accept`/`reject`
decision; no case is dropped after seeing a disagreement.

## Donor's own tests

The unfiltered donor suite at the pinned commit was run twice: once in the
scratch probe and once in the imported port. Both ended
`168 passed; 8 failed; 0 ignored` with exit 101. Every failure is a CAVP fixture
case that cannot open `../thirdparty/cavp/*.rsp`; the three CAVP/Wycheproof
submodules are excluded from the snapshot by the recorded `excluded_paths`.
With those environment-bound cases filtered by name:

```
cargo test -p graviola --lib -- --skip cavp
exit 0; 167 passed; 0 failed; 0 ignored; 9 filtered out
```

The eight failing cases are recorded as skipped-by-environment, never as
passes. No donor check, test or fixture was weakened.

## Dudect-style timing

Commands: `QUALIFY_OPTIMIZE=ReleaseFast ./zig build qualification-timing`
(exit 0). Each population has 512 interleaved samples of one operation with a
fixed secret and one with a freshly varied secret; 64 warm-up samples precede
measurement. Welch's t-statistic is computed over the two populations. The
lane fails when `|t| > 10`.

| Operation | Fixed ns | Random ns | t | Verdict |
| --- | ---: | ---: | ---: | --- |
| X25519 | 79,743.0 | 80,039.1 | -1.662 | no-leak-detected |
| ChaCha20-Poly1305 | 15,538.1 | 15,603.3 | -1.350 | no-leak-detected |
| AES-256-GCM | 4,470.3 | 4,479.2 | -1.107 | no-leak-detected |
| SHA-256 | 3,776.1 | 3,769.8 | 1.644 | no-leak-detected |

Four operations, 512 samples each, 0 failures. This is a single-host,
single-run statistical screen, not a formal `dudect` installation or proof of
absence of leakage; secret-dependent branches that do not change latency at
this sample count would not be detected. Exact tool error if a formal dudect
runner were required: not installed on this host (`command -v dudect` returns
no path), so the in-tree Welch test is the recorded evidence.

## Ed25519 CertificateVerify

The native backend advertises `.ed25519` in
`capabilities.certificate_verify_schemes`, `signatureSign` supports the scheme
with a raw Ed25519 seed key, and `certificate.zig` verifies the signature over
the exact RFC 8446 §4.4.3 context plus transcript hash through
`std.crypto.sign.Ed25519`.

The registered test
`verifySignature: Ed25519 CertificateVerify accepts a genuine signature and
rejects a tamper` uses a self-signed Ed25519 leaf fixture generated from the
committed `ed25519_key_pem` seed (`ed25519_cv_cert_der` in
`tests/fixtures/fixtures.txtar`, valid 2026-11-26 through 2036-11-23), signs
the context, verifies it through the production `verifyServerSignatureWithSchemes`
path with `.ed25519` offered, and requires a flipped signature byte to fail
with `SignatureVerificationFailed`. The `PrivateKey.fromPemAuto` capability
test now asserts acceptance on native and keeps the rejection assertion for
libcrypto oracles.

`./zig build test-unit -Dmodule=tls -Dcrypto=native --summary all` →
exit 0, **368 passed, 0 failed, 12 skipped** in the primitive test binary and
12 passed, 0 failed, 1 skipped in the core binary. Baseline before this lane
was 367 passed, 0 failed, 12 skipped; the added test accounts for the increase.

## Measured throughput and handshake cost

Commands: `QUALIFY_OPTIMIZE=ReleaseFast ./zig build qualification-bench` and
`QUALIFY_OPTIMIZE=ReleaseFast ./zig build qualification-handshake` (both exit
0). 20,000 iterations per primitive; 64 in-memory TLS 1.3 handshakes. Both
sides are optimized builds on the same host. The primitive loops have
equivalent work on each side, but they are small local captures, not a
multi-run benchmark study.

| Operation (ns/op) | native | graviola | Ratio native/graviola |
| --- | ---: | ---: | ---: |
| SHA-256, 32-byte input | 25.5 | 35.5 | 0.72 |
| AES-256-GCM, 16-byte record | 148.2 | 311.2 | 0.48 |
| ChaCha20-Poly1305, 16-byte record | 466.0 | 276.4 | 1.69 |
| X25519 | 72,497.6 | 34,500.4 | 2.10 |
| Ed25519 sign | 94,040.1 | 13,742.8 | 6.84 |
| ML-KEM-768 keygen | 23,758.4 | 9,017.4 | 2.63 |
| ML-KEM-768 encaps | 39,225.2 | 18,505.9 | 2.12 |

In-memory TLS 1.3 handshake, native: **802,300.8 ns per handshake** over 64
handshakes (51,347,250 ns total). The oracle reports
`SKIP no TLS implementation in oracle` for this row: graviola is a primitive
library, so there is no comparable handshake cost to claim. Native wins the
SHA-256 and AES-GCM rows and loses the others; these are measurements, not a
claim that the whole TLS stack is faster or slower.

## Required repository gates

Every command below ran on this worktree and exited 0.

| Check | Command | Result |
| --- | --- | --- |
| Offline check | `./zig build check` | exit 0 |
| Lint | `./zig build lint` | exit 0 |
| Unit, native | `./zig build test-unit -Dmodule=tls -Dcrypto=native` | exit 0; 368 pass, 0 fail, 12 skip |
| Unit, default | `./zig build test-unit -Dmodule=tls` | exit 0; 368 pass, 0 fail, 12 skip (default is now native) |
| XSH contract | `./zig build test-xsh-contract` | exit 0; 1/1 tests passed |
| Export | `./zig build export-check` | exit 0; 562 files, 12,060 KiB acquired closure |
| M0 gate | `./zig build gate` | exit 0; fresh and relocated consumers pass |
| M1 gate | `./zig build gate-m1` | exit 0; fresh and relocated consumers pass |
| M2 gate | `./zig build gate-m2` | exit 0; fresh and relocated consumers pass |
| M3 gate | `./zig build gate-m3` | exit 0; fresh and relocated consumers pass |
| M4 gate | `./zig build gate-m4` | exit 0; fresh and relocated consumers pass |
| Standards | `standards select --base 4626b36e`, `standards gate --base 4626b36e` | both exit 0 |
| Whitespace | `git diff --check` | exit 0 |

## Not proven, and the remaining step

- No owner production sign-off exists. This lane records evidence only; the
  label and the release decision belong to the owner. Do not read this file as
  approval.
- No independent third-party security audit of the native backend was run on
  this host. The graviola lane is an independent implementation comparison,
  not an audit.
- No formal `dudect` binary is installed; the in-tree Welch screen is the
  recorded timing evidence, with the limits described above.
- No Linux aarch64 or x86_64 native run was available in this lane; the
  measurements are macOS arm64 only.
- The graviola handshake row is a skip, not a pass. No TLS comparison against
  graviola is claimed.
- Donor's CAVP-dependent tests are environment skips, not passes; eight cases
  failed in the unfiltered run because the submodule fixtures are excluded.
- Performance numbers are single-host, single-run captures and are not a
  substitute for a repeatable multi-run benchmark on the deployment targets.
