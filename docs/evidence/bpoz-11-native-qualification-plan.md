# BPOZ-11: exact-current native crypto qualification plan

No production approval follows from this document or from the preceding
monorepo gate. The owner decision remains explicit (BPOZ #37).

## Independent audit

Historical `libs/tls/QUALIFICATION_EVIDENCE.md` binds its Wycheproof/CAVP,
graviola comparisons and macOS arm64 timing to BPOZ commit
59e031226bd021488ec99487442137202521415e. It recorded 4,742 vector passes,
zero failures and 294 skips (5,036 total), 3,611 differential rows with *reported* agreements (invalidated below),
and an in-memory Ed25519 CertificateVerify test and primitive benchmarks.
The historical donor unfiltered suite had missing CAVP fixtures and failed
eight tests; its filtered suite was 167 pass, nine filtered. These are not
current Linux results.

At BPOZ main 7abd9d1b394a548e29559d563f3f44bd406c757c, PR #207 tested
synthetic 4f14dc7af7f09f13c93a35057b438e51fcd3fb9a, whose tree
8ae06f4be7a6cc12600b5dbf63181d110e6b9df3 equals the landed tree.
Run 52221262913's combined artifact 18019539170 has SHA-256
be92e19c0eaf5bd05223b664bf1621617bf6669e7d88884d78bba6522eea5831.
Actual M3 profiles on both native Linux x86-64 and arm64 musl (Zig
0.17.1) pass fresh and relocated consumers with egress denied and
independent caches. The exported downloader resolves TLS's native default
and exercises composed TLS 1.2/1.3 downloads, trust, DNS deadlines,
hash checks, decompression, and rooted extraction. This corrects the
historical absence of native Linux *integration* evidence.

The same artifact's test profiles do not invoke
`qualification-vectors`, `qualification-differential`,
`qualification-timing`, or `test-unit-tls`. The original primitive
source was reorganized into `libs/crypto`, whose current closure includes
new native PQ and ARM hardware backends. The qualification drivers
also changed. The current standalone crypto readiness document still
treats native as a development/iteration backend without independent
security review, while the monorepo's release profile mandates native.
Reconcile those distinct claims before unconditional approval.

### Differential erratum

The prior comparator omitted the actual value. Both the native Zig
`processFile` and Rust oracle `main` emit `index result` with two fields.
The prior `compare.py` checked only the ID and an optional third field.
For example, native `1 accept` and oracle `1 reject` were reported as
agreeing. The 3,611 historical rows establish the expected input
denominator, not independent agreement. Their values must be rerun
with the corrected comparator, which requires exact canonical values,
sequential IDs, and the complete input-bound denominator. It also
refuses invented passing/skipping vector rows. Keep the original
report as historical with this explicit erratum, and do not cite its
agreement as a correctness claim.

### Timing screen erratum

The historical timing report is a single-host, single-run statistical
screen, not proof of no leakage. A source review of its surviving driver
found that only the X25519 operation consumed the varied secret. Both
AEAD operations used the same key in the two reported classes, and SHA
used identical input; those three rows cannot establish fixed-versus-
varied secret evidence. The reported iteration count did not scale the
operation count. A zero-variance Welch denominator was reported as zero
rather than an insufficient distribution.

The focused harness follow-up is designed to correct these defects:
typed inputs carry each operation's actual selected secret, paired order
is randomized before measurement, iterations are executed, and nonfinite
or degenerate statistics refuse. SHA is explicitly an identical-input
repeatability control, not a secret screen. Passing the resulting bounded
screen is still not a formal dudect result or a side-channel security proof.
Preserve the historical measurements as historical, with this erratum.

## Source-bound oracle identity

Graviola imported source is pinned at
6c519493cbb3289f2d9421afaa1f990f727eea01. Preserve and record the local
adaptations: e5fa2b0da37a224683fde51507adeb46286880f4 imported the donor;
f6a9a4d8ea7b6674015ad2d1477f5fc9eed473bf narrowed the workspace and
materialized README; 2ce0f282085d2f2b5cfd7250ce3e07ae5b2b9526 removed
Cargo build outputs; 9bbd728b8951c9fc14384ff662a1b21a26176fe9 removed
Clippy attributes/component. Inspection of the last change shows no
primitive logic change. The native oracle uses the pinned
`nightly-2026-11-09` Rust toolchain, not a shipped crypto dependency.
Record actual rustc/cargo versions and host target. Do not use an
unpinned external donor or silently restore excluded fixtures.

The pinned vector files and converter are byte-identical between the
historical and inspected current revision. Expected record totals below
therefore remain the acceptance targets for a current rerun, not evidence
that rerun has occurred.

## Exact next gate (native amd64 AND native arm64)

Use the inspected current tree plus the reviewed harness follow-up
and any owner-approved integration changes, on each *native* Linux musl
deployment architecture. Freeze and record the exact source revision,
toolchain payload and image/cache identity. Existing repo tooling is
sufficient; do not add a separate CI framework. A clean checkout, pinned
toolchain, offline dependencies, Python for the existing QA converter,
and the pinned test-only Rust oracle toolchain are needed. Verify the
target ABI and actual compiled native provider capabilities, especially
ARM hardware support used by the shipped profile. Save actual results
and per-case skip reasons, not only green job status; no cross or emulated
run is counted as native.

1. Run the new pure harness tests and normal native provider/TLS
   regression tests. Ensure the native default is actually selected and
   the expected independent vector suites for present PQ and AEAD paths
   execute. Do not pass by leaving required tests disabled.
2. Run current known-answer/rejection vectors through the native
   qualification driver against the committed independent corpus. The
   unchanged corpus expects exactly 4,742 passes, 0 failures, 294 skips.
   Keep the original skip reasons (e.g. acceptable encodings, unsupported
   lengths), do not upgrade skipped cases to passes; if a consciously
   changed test contract alters totals, review each row first.
3. Run the graviola differential on its exact imported/adapted source:
   require all 3,611 exact results to agree, zero disagreements, and
   sequential IDs from the unchanged input corpus. This is a new gate,
   not an already established historical agreement. RSA is not in that oracle's
   differential surface; its known-answer and production-mode TLS tests
   remain separate. New ML-KEM and ML-DSA paths require their actual
   current ACVP/native contract tests; historical ML-KEM-768 seed keygen
   does not cover all current PQ functionality.
4. Run the corrected bounded ReleaseFast timing screen on a quiet native
   host with no other build or benchmark lanes competing. Require all
   four rows (three actual fixed-versus-varied-secret screens and one
   SHA repeatability control), valid finite statistics, the stated
   iterations and 512 samples per class, no threshold failure, and
   stable control. Record timing inputs' synthetic policy and actual
   host/compiler. Repeat independently if production timing evidence is
   needed, using deployment-target conditions; maintain an explicit
   separate status for formal dudect/independent review, neither supplied
   by this bounded screen.
5. Rerun the existing native M3 fresh/relocated integration profile at
   the exact combined revision if any production crypto or caller source
   changed. Check native linked artifacts and release refusal of
   libcrypto explicitly. Preserve M3 as a composition gate, not a
   substitute for the primitive evidence.

### Existing command recipe

In the frozen checkout on each native host (isolated writeable caches;
no downloads during measurement). Use its normal verified `./zig`
launcher and pinned Rust toolchain. Review `tools/qualification/run.sh`
before execution: it invokes its own default-native builds and writes
results under `.work/tmp/qualification`. Keep that directory's outputs.

```sh
./zig version
rustc --version
cargo --version
./zig test tools/qualification/src/timing_harness.zig
./zig build test-unit -Dmodule=crypto -Dcrypto=native
./zig build test-unit -Dmodule=tls -Dcrypto=native
./zig build qualification-vectors
# Expected vector summary:
# qualification: vectors results pass=4742 fail=0 skip=294
export CARGO_NET_OFFLINE=true
# Use the already provisioned pinned nightly-2026-11-09 toolchain.
CARGO_TARGET_DIR="$PWD/.work/tmp/qualification/cargo-target" \
  cargo build --locked --offline --release \
  --manifest-path tools/qualification/oracle/Cargo.toml
./zig build qualification-differential
# Expected differential summary:
# qualification: differential results agree=3611 disagree=0 total=3611
QUALIFY_OPTIMIZE=ReleaseFast ./zig build qualification-timing
```

The updated compare.py rejects malformed, mismatching, missing,
reordered and duplicate records, including jointly truncated outputs.
It binds the exact result count to the generated input. Check the exact
historical input denominator and input digests against the frozen corpus;
archive the generated protocol files and per-row result files. Timing
output must explicitly distinguish the three secret-class rows from the
SHA repeatability row, and a degenerate distribution is a failed screen,
not a pass. No scalar timing metric proves constant-time behavior.

## Recommendation and remaining authorization

Do not grant a blanket native production signoff based on old macOS
primitive data plus current Linux integration. The next indispensable
engineering evidence is exact-current primitive/native regression on
both Linux deployment targets, amended timing harness evidence, and the
standalone/module production-policy reconciliation. Independent security
review and formal timing qualification remain absent; explicitly decide
whether they are required for the intended exposure rather than implying
they happened. As the roadmap says, neither CI nor ticket ownership
constitutes Joshua's production signoff.

## Native correction proof on frozen base 1911a056

Completed dual-native Linux proof run 52241728118 on test-only source
`0990320b6df3eaca5c725616cfce1813b7347541` and exact wrapper
`f5663ec6b27da27f3c18b3fb75673b1ea588de1d`. Both native jobs passed:
AMD64 crypto 65 pass/11 explicit skip; ARM64 72 pass/4 skip; both
4742 passing vectors and 294 recorded skips, both strict value comparisons
3611/3611 with no disagreement. The resulting exact native and corrected
independent Rust oracle bytes have SHA-256
`4c590475eb9f4feb29434f8d8d7d74140bfc1b4b539314b4626fd857c558db4c`.
Two pinned Rust HKDF boundary tests passed on each native architecture,
and an independent RFC 5869 HMAC expansion agreed on all 163 HKDF rows,
including the six maximum-length rows rejected by the previous test-only
oracle wrapper. The native provider source was not changed.

Pinned static-musl OpenSSL 3.6.5 peer independently qualified actual TLS
on each architecture (1087/1102 with 15 skips, interoperability 28/29
with one skip, fixture tests 10/10, all six required Ed25519/ML-DSA
client/server cases). The original archived exact proof artifacts and
their verified manifests are retained on the evidence branch
`codex/bpoz-11-proof-run52241728118-evidence`; prior failed attempts
are separately preserved, not hidden or interpreted as successful comparison.

This eight-file test-harness rebase is on frozen main
`0c0ffc27324aa0c93fc170335646b64cdd4d8862`. The production crypto/TLS
direct source closure is unchanged from 1911a056, but the TLS module
imports production stdx, whose source changed, and root build/catalog
wiring plus pinned QA inputs changed. Therefore the current rebased
native tests, exact value comparisons and peer checks must run once on
this source; prior primitive mathematical evidence is not sufficient to
claim a bit-identical current integrated product. Quiet-host timing,
independent security review and explicit owner production sign-off
remain separate holds.

## Exact frozen-current Linux proof complete

The final test-only source `479b395fc1384c5102c60571e0ad18a6bce42f1c`
on frozen main `0c0ffc27324aa0c93fc170335646b64cdd4d8862`
passed both native Linux AMD64 and ARM64 one-off jobs in run
[52244554668](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52244554668)
(workflow `e6cfdb4514e4135a3e49316189db78746b3ddb70`). The newer
current-pinned QA image and stdx/build dependency closure were actual
inputs. The qualification scripts, corrected oracle and harness are
test-only; no native provider or product pin changed.

| Contract | Linux AMD64 | Linux ARM64 |
| --- | --- | --- |
| Native crypto/ACVP/CAVP | 65 passed; 11 explicit skips | 72 passed; 4 explicit skips |
| Independent comparator negative/positive controls | 5/5 | 5/5 |
| Timing-class/counter/degeneracy/reporting helper controls | 4/4 | 4/4 |
| Static pinned Rust HKDF oracle unit boundaries | 2/2 | 2/2 |
| Actual vector verdicts | 4742 pass; 294 explicit skips; 0 fail | same |
| Strict independent Graviola exact result values | 3611/3611; 0 disagree | same |
| Pinned OpenSSL 3.6.5 static-musl TLS tests | 1087 pass; 15 skips; 0 fail | same |
| Native TLS peer interoperability | 28 pass; 1 skip; all six required Ed25519/ML-DSA controls | same |
| TLS fixture tests | 10/10 | 10/10 |

Independently verified both original ZIP digests and all 70 manifest
members, and actual four raw input/native/oracle/vector wires are
byte-identical across architectures, as well as to the previous passing
exact dual-native run 52241728118. The strict independent result SHA-256
is `4c590475eb9f4feb29434f8d8d7d74140bfc1b4b539314b4626fd857c558db4c`.
Independent RFC 5869 HMAC expansion matches both arms on all 163 HKDF
rows. The native maximum valid sizes are demonstrated by the exact
outputs, and the test-only oracle rejects max+1; the six invalid-size
native vector rows remain explicit skips, not execution credit.
Other vector skips remain 254 x25519, 29 ed25519, one each p256/p384
and one each rsa_pkcs1_256/384/512. The actual skipped test names are
in the original raw logs; native-only results do not qualify every
approved-only/oracle/architecture-specific alternate route.

The exact current artifact evidence (including raw ZIPs, source identity,
SHA manifests and independent HKDF receipts) is archived at
[evidence commit 96fa574](https://github.com/joshuarli/big-pile-of-zig/tree/96fa57497866bfa66195cc2c15d13283236cb07f/docs/evidence/bpoz-11-native-proof-run52244554668).
AMD64 original artifact 18029357489 SHA-256
`912f0f0dea4b83a3a7a66414d264b55317c0d8b85c9bedcab78c9420bac59fc2`;
ARM64 18030357381 SHA-256
`36e1e13f1cd745b599d7d2fc34d9a2f95e7794fca3c2eab20013a49fcafc3e4d`.
Historic failed receipts and the exact test-only oracle defect diagnosis
remain preserved separately; no prior false comparison is credited.

This closes the measured technical correctness requalification on the
frozen source, not a blanket release or certification. **Production
owner sign-off is still held**. The timing helper contract has been
verified, but no quiet-host side-channel screen has been performed.
Execute the exact revision-bound native artifact at both `timing 1 512`
and `timing 8 512` on isolated, quiet AMD64 and ARM64 deployment hardware,
record hardware/binding and all class verdicts; SHA is a repeatability
control only. No formal dudect, independent third-party security audit,
or constant-time proof is implied. Owner must explicitly decide the
readiness/exposure and approved-only policy before disposition.

## Hosted timing diagnostic (explicit noise hold)

Run [52248852218](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52248852218)
used the exact previously qualified static native binary bytes from source
479b395 and proof52244554668, recreated that source's pinned QA image,
and executed one predeclared sequential native hosted job per architecture.
Controller/workflow source `7ce73e1788915beaa493d6708eba1848f65629fe`.
No crypto source, provider or pin change and no crypto binary compilation.

Each architecture attempted the same fixed seeded shuffled schedule of
five process launches each for 1 and 8 real iterations ×512 paired samples.
Every process's four rows retained, no repeated runs, outlier removal,
favorable filtering, or pooling. The target was pinned to a single guest
CPU and monitor to another visible core, with actual affinity, idle,
steal, sibling, cgroup, CPU/wall and context-switch checks; fixed
predeclared per-run involuntary context-switch limit was
max(3, ceil(5 × process wall seconds)). Across repeats the independent
same-arm process-mean drift limits were median 5% and maximum 10%.
Individual per-sample timings are not emitted by the unchanged native
harness, so raw aggregate reports and run-level OS counters are archived.

| Observed diagnostic | AMD64 | ARM64 |
| --- | ---: | ---: |
| Complete process reports, all 4 threshold rows | 10/10 | 10/10 |
| Same-arm drift controls within declared limits | 16/16 | 16/16 |
| Worst pairwise drift | 1.84% | 1.10% |
| Max absolute t, X25519 | 2.171 | 1.809 |
| Max absolute t, ChaCha20-Poly1305 | 1.466 | 1.014 |
| Max absolute t, AES-256-GCM | 1.701 | 1.266 |
| Max absolute t, SHA same-input control | 2.262 | 2.195 |
| All guest admission checks | 2/10 | 4/10 |
| Admitted 8-iteration runs | 0/5 | 0/5 |

Both overall jobs correctly returned
`HOLD_GUEST_NOISE_OR_SCREEN_FAILURE`. All 80 raw threshold summaries
and 32 same-arm controls passed, but 14/20 attempts failed the strictly
predeclared noise admission solely due to involuntary context switching.
AMD64 eight-iteration runs had 19–22 switches and three one-iteration
failures had four; ARM64 eight-iteration runs had 7–16, and one
one-iteration failure had 64. Every other guest admission criterion
passed. This does not establish dedicated physical-core exclusivity,
and no subset of the attempted process reports is selected as a pass.
The superficially stable workload timings are diagnostic information,
not an admitted quiet-host result or an absence-of-leakage claim.

Both original ZIPs and all 82 manifest members were independently
verified and are retained with every attempted run and policy at
[evidence commit 187c33b](https://github.com/joshuarli/big-pile-of-zig/tree/187c33b195f86fa32bbbf0a566d68d32765f1260/docs/evidence/bpoz-11-native-timing-run52248852218).
AMD64 artifact18030103487 SHA-256
`3c93fc22f32a441e7e66b9a584fbaabf49efa60afa639830860f097a0638ff90`;
ARM64 artifact18029684347 SHA-256
`734dee9e2b5eca9ae0685ffa8fade58c4a2fec5e0880f047a6c13ade3b4726fa`.

**No additional hosted retry is approved or needed.** The remaining
timing gate requires isolated quiet native deployment hardware under
unchanged or independently predeclared controls. Both correctness
qualification and the separate hosted noise refusal remain intact;
owner production sign-off, a formal dudect run, independent security
audit and constant-time proof remain explicitly held/not established.
