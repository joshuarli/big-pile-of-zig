# One-off BPOZ-11 primitive proof

Staged inertly, **not run**. The source candidate is exact
1eff127617f1861dfbb416c9098407befc218a6e; source tree
626a021195c1b386c9aae64cd4de6e5c3fc9d675, based on landed main
1911a0569818fbb7adc463d51d4fdd68dbe983cd. Timing and comparator files are the
exact tested staged blobs. Workflow files do not modify that source.

Matrix two native musl hosts, max-parallel 1. The controlling parent may
activate this *one* proof by creating the distinct trigger branch
`codex/bpoz-11-proof-run-main1911-1eff127` at the reviewed workflow commit.
Do not create it earlier. No PR, main, workflow_dispatch or schedule triggers;
ordinary BPOZ CI only watches main or PRs. Do not merge the proof workflow
or its scripts into main. Delete the activation branch only when parent
records evidence, following the repository's normal ref lifecycle.

The proof uses BPOZ's existing native qualification image and its bundled
verified Zig, the independently verified native musl Rust image and dated
toolchain (Forge release's same pin), exact Cargo.lock and network-disabled
oracle build/run. The primitive/TLS gates use native CPU, and the historical
vector protocol is rerun with the ReleaseFast target product. Raw native and
Graviola outputs must agree exactly; historical 3,611-row agreement is
invalid evidence because the old comparator ignored the value.

The native TLS tests spawn the OpenSSL CLI directly, including six
Ed25519/ML-DSA-65 socket directions. The existing native QA image has no
explicit compatible OpenSSL peer; the old reference workflow uses apt, which
is unsuitable. This one-off proof builds the upstream OpenSSL 3.6.5
test peer from exact official source (55,078,161 B, SHA256
a2157c2830efdec3788939b00c9b0638306d3f0bbb76dc4832ee503bb397df98).
The existing fleet musl compiler image has rustup, LLVM, cc and make, but
no Perl. Independently fetched and SHA256/size checked six native-musl
package assets (three per architecture) are pinned in the script for
**only the isolated disposable test-peer builder**; local offline
`apk add` verifies the packages in that container. No host apt/unpinned
packages, no GNU libc, no package additions to BPOZ or the QA environment.
If signature admission, source build, static linkage, or required ML-DSA
support fails, the named peer step fails and native TLS remains blocked,
while already-independent primitive and oracle steps still run.

Require native ACVP ML-KEM768/1024 keygen/encap/decap (10 vector rows),
ML-DSA44/65/87 (six vector rows), AES CAVP (100 vectors), ChaCha RFC8439,
SHA2 CAVP (19 rows) by exact named PASS output; source tests assert
nonempty denominators. Native vectors require 4,742 pass, 294 named skip,
zero fail; 3,611 differential rows actual matching values. Test-only
OpenSSL CLI is static and separate from provider's linkage.

The hosted runner's co-tenancy is unknown. Timing qualification is held,
not claimed: the exact artifact and commands are retained for a quiet
native host, with separate owner review and formal timing/security policy.
A green correctness proof is not blanket production approval.

## First AMD64 run and wrapper-only repair

Run 52232455871, AMD64 job 161523149524, artifact 18024273006: exact
source/toolchain setup, native crypto/ACVP/CAVP and ReleaseFast vector/raw
native differential lanes passed. Rust acquisition and OpenSSL peer
both stopped at `command -v cc` (exit 127 after pinned rustup/Perl
observation). Actual independent comparison and TLS were not run.
The existing pinned musl image's authenticated public config history
shows CC=/opt/llvm-musl/bin/clang, native CARGO_TARGET linker env,
/usr/lib/musl-crt/<native-musl-target>, /usr/lib/libc.a and native CRT
objects copied from pinned musl source, clang.cfg with -B/-L, and
/opt/mold/bin/mold. Retry uses those exact paths, verifies version,
configuration, hashes, musl host, static ELF compile/link execution,
and Rust native linker flags. It preserves exact sources, all original
input pins, checks and timing hold; no ambient cc/GNU fallback.
