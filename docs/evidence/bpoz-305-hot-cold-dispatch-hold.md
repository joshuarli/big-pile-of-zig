# BPOZ-305: hot/cold dispatcher source qualification (timing hold)

Source `41faf33292d3c0f9c9ff29e286985e30f026b40b`, tree
`c3efb1535e54c9024c5f5e081aeab3c464f8e025`, evaluator
`e41c35ca9b784976c2beb8688b547ec98c82540c`, based on independently
qualified scalar corridor `8c45cd114873fde91fbd75b9d3351e15c2c9fd24`.
No production merge or timing qualification.

[Run 52552673195](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52552673195)
(job 162598833899, driver `bd8fc904d72a097686c3f7e8e50c594ae23bd8df`)
**failed** at structural verification. Exact source admission and shipping-profile
package build succeeded; all 51 behavior control pairs passed. Focused native
unit tests were skipped by step ordering and were executed separately below.

The immutable correctness archive (artifact 18158917484, 503,427 bytes,
SHA-256 `d76fc6477df6fc6ff8f5aef1c8b7df363e8f9e9659ea7dfd56d27fadddc08da9`)
retains the failure and raw hosted disassembly; all 488 names unique, all CRCs
valid. The immutable product archive (artifact 18160036316, 57,848,486 bytes,
SHA-256 `c0a2f0e6ec83029ab7a904b82dc59fcf52dd09afde339cc44a7eef412d16957d`)
contains a single 58,038,259-byte tar with SHA-256
`2461fac0fbb2df96c2f5a9a6c54fd9d08620dfa8794be11777c2acbed6d342f1`.
Manifest matches the hosted receipt byte-for-byte; exact Zig 0.17.1,
x86_64-linux-musl, x86-64-v3+aes+pclmul+adx, ReleaseSafe, native_tests=false,
XSH b293. Every executable hash was independently recomputed; all three
ELF64 x86-64, no PT_INTERP.

| Product | Bytes | SHA-256 |
|---|---:|---|
| zxsh | 79,129,736 | `6160f57051ce7913d17c547bf4547f4458a8e692a131ab7208fa176567c76887` |
| zxsht | 94,421,744 | `e8e1abe96e0476a976f714a5d404202c89ec27e247f61283cda823465c5c700f` |
| helper | 4,720,560 | `ac7ec065e5046a6dbd5a58d48dec945f5f6a4060594f67b8cc549d3847ac91c4` |

## Structural gate

The failed parser used `sub\s+(?!\$0x).*%rsp`: backtracking the whitespace
could falsely classify the actual `sub    $0x128,%rsp` as dynamic. This is
a driver error, not a large candidate frame. The corrected inert verifier
captures and strips the entire operand before checking the immediate,
checks all hot stack subtractions (not only the prologue), and requires
actual direct call targets. It passes 13 positive/refusal controls, including
dynamic subtraction, malformed stack-probe sequences and wrong call targets.

Artifact-only replay of the exact 8c45 and 41faf binary bytes accepted
all six original structural constraints. No rebuild or measured speed claim.

| Symbol | Machine-code bytes | Explicit stack reserve | Probe |
|---|---:|---:|---|
| 8c45 dispatcher | 156,073 | 84,184 | yes |
| 41faf hot dispatcher | 868 | 296 | no |
| 41faf cold dispatcher | 157,174 | 84,072 | yes |
| 41faf driveLocal | 68,981 | 54,424 | yes |

The original `driveLocal` direct call now targets the 868-byte thin wrapper,
never the cold dispatcher directly. The wrapper calls the cold dispatcher
only on fallback, and the scalar corridor remains a separate 2,432-byte
symbol with no large stack-probe prologue. This is structural evidence,
not end-to-end CPU attribution.

Reproduce with the already archived 8c45 product (artifact 18156387644;
exact zxsh SHA-256 `ea64efb89961b3d98c944eccf533f36ec6ba6cc5a490c72f74fad8fd80bd4536`)
and 41faf product above extracted to `products/baseline/bin/zxsh`
and `products/opt/bin/zxsh`. Run
`python3 -I -B .github/proof/bpoz305-hot-cold-structure.py evidence products`.
The corrected replay's JSON receipt is adjacent to this document.

## Behavioral verification

Independently regenerated all 45 ordinary test source/stdin pairs (43
frozen archive cases and two new scoped ownership witnesses), checked every
record digest against actual raw stdout/stderr and expected status/diagnostic,
and recomputed match for 13 unchanged IR profiles. Ten raw trace events
matched with only start/duration time normalization. Both coverage result
pairs and three real external TERM-after-readiness pairs (ordinary, hook,
registered defer) matched exact bytes and status. No timing samples.

## Focused native unit closure

The exact-source unit-only [run 52557120575](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52557120575)
(job 162614407782, driver `1ea4e0da149f0677cd714862d99b4fbd2eafe8d0`)
passed **20/20 build steps and 5/5 tests**. It checked out source 41faf and
verified source, tree, evaluator blob, clean worktree, pinned b293 and native
CPU flags; direct Zig 0.17.1, x86_64-linux-musl, ReleaseSafe,
native_tests=false, one test-filtered job. The test graph compiled its
required tools, but no experimental package/build or performance run was
issued. No other native matrix.

Archive 18159144770 is 1,370 bytes, SHA-256
`1c7d929f3fdc5c43f467c630421982929434b94a701387eb20b321af27ab709f`.
All seven members unique and CRC-valid; exact source/tree/evaluator identity
and Zig version read from the archive, unit.status=0, unit.log reports
`run test 5 pass (5 total)`. The source contains three named tests selected
by the substring (complete scalar step/refusal, observer/cancellation
boundaries, and hot/cold ordinary scope events); the reported total is
five including the test graph's other selected entries, not five invented
named tests. The third exercises all explicit hot admission flags, worker,
deadline, observers, pending primary/secondary, frame/PC bounds, ordinary
entry/leave events, labeled/transfer refusal, registered cleanup, and
allocator failure preserving the canonical PC.

**Bounded source qualification complete; timing/production HOLD.** The original
hosted job remains failed; independent artifact replay is not a retroactive
green CI result. Both its exact product/behavior artifacts and the separate
source-bound native unit gate are now verified. No production promotion or
absolute speed claim; qualification has not been run on latest integration
main and does not imply full semantic parity. The matched quiet-host
qualification below is the next independent experiment.

## Quiet-host matched-product experiment (not activated)

Use three archived matched shipping products, no rebuild. A is the canonical
f95 product; B the scalar corridor; C the hot/cold successor. Do not combine
with previous noise-held patches or silently substitute newer candidates.

| Arm | Source | Product ZIP artifact | ZIP SHA-256 | Inner tar SHA-256 |
|---|---|---:|---|---|
| A | `f95f0d4047e7d72aabe1813d836346b7701e498c` | 18150893484 | `443ed5c233e686e4986540a1f71564347d391ed0c79bc05545b2178048119901` | `635a23e4bd7f023c34ad050e6828c115ad929490900019ec2463cc0a378ecf92` |
| B | `8c45cd114873fde91fbd75b9d3351e15c2c9fd24` | 18156387644 | `4788c6dac9e925694055174326b58d24ec062b8a0c3869263e2ee70dad77e2f6` | `7d86d3a3de42dde95956cb6fdaf6927607331de155f55f6c44e793d136a014ea` |
| C | `41faf33292d3c0f9c9ff29e286985e30f026b40b` | 18160036316 | `c0a2f0e6ec83029ab7a904b82dc59fcf52dd09afde339cc44a7eef412d16957d` | `2461fac0fbb2df96c2f5a9a6c54fd9d08620dfa8794be11777c2acbed6d342f1` |

The exact A/B/C zxsh executable hashes are, respectively,
`ce326ec9f4feeb1425f9f288e8f6fb1a49a547516cb103e7026897e0ded7652b`,
`ea64efb89961b3d98c944eccf533f36ec6ba6cc5a490c72f74fad8fd80bd4536`,
`6160f57051ce7913d17c547bf4547f4458a8e692a131ab7208fa176567c76887`.
Require exact archive/member digests, no duplicate or unexpected paths,
copies with all three executable hashes from the manifest, no PT_INTERP,
x86_64-linux-musl and identical ReleaseSafe/native_tests=false CPU/profile
envelope before timing. A's ZIP has a separate release manifest and archive
receipt; B/C's ZIPs each contain a single tar. Admit only the original native
fixture image `oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f`
on real compatible x86-64 hardware, no cross/emulation.

1. **Host gate:** owner-authorized exclusive quiet Linux host or reserved
   physical CPU with its SMT sibling unused; record CPU model, topology,
   kernel, affinity, frequency/governor visibility, cgroup and actual
   per-CPU counters. Require >=90% idle and zero steal over two seconds on
   the selected CPU(s), no throttling or competing jobs, stable accessible
   topology and CPU feature set. Pin every sample to the same admitted
   CPU via ordinary affinity. Do not change the governor, system services
   or privilege to manufacture an admission. Read-only environment inventory
   at this receipt: Sentry offline; only shared Dot cloud computer online.
   Threadripper not independently connected, no exclusive host established.
   No hosted timing and no benchmark until admission is real.
2. **Fixed workload/fixture:** reuse exact three 262,144-item index-byte-at,
   direct-byte-iteration and range-sum source scripts and generated inputs
   from artifact 18158917484, comparing the known source and stdin digests.
   Byte input is `b"a"*(n//2-1)+"é".encode()+b"b"*(n//2-2)+b"\n"` (n=262144);
   all three fixtures assert exact sums. No source edit, dependency fetch,
   trace, coverage, prep-profiler or instrumented build. Set
   `XSH_PREPARED_CACHE=off`, same literal hardlinked binary/source path,
   separate equally fresh writable sample dirs, same environment and stdin
   bytes. Warm file pages using one excluded untimed successful invocation
   per arm per workload, then no cache flushing or filtering. Each
   preflight checks exact status/stdout/stderr; mismatch stops the run.
3. **Balanced fixed collection:** four rounds, each for all three workloads.
   Six pair types per workload per round: AA, AB, BC, CC, AC, BB. Rotate
   workload and pair start offsets each round; mixed pair orientation
   alternates AB/BA/BA/AB (equivalent BC/CB/CB/BC and AC/CA/CA/AC). Preserve
   adjacent pair order, one sample at a time, 72 pairs / 144 observations
   total: four AA, BB, CC and four AB, BC, AC per workload. No adaptive
   repetition, outlier removal, substitution or retries. Collect actual
   child CPU (user+system via wait4), monotonic wall, raw exit/stdout/stderr,
   source/input/output/binary digests, exact sequence, affinity, before/after
   per-core idle/steal and cgroup throttling; retain raw receipts even on hold.
   Prefer same actual CPU/fixture for all three arms; no timing while other
   qualification/build agents are running on that physical core.
4. **Predetermined analysis:** orient AB as B/A, BC as C/B, AC as C/A for CPU
   and wall. Same-arm noise = maximum of max(x/y,y/x)-1 over its four pairs.
   Require <=5% per same-arm/workload CPU and wall; any drift/host-control
   failure is HOLD_NOISE or HOLD_HOST, no rerun of the same rejected sample
   set. Report all medians, individual ratios and the pairwise noise bounds.
   An effect is robust only if *every* mixed pair beats the largest relevant
   same-arm drift bound in the same direction; no median-only claim.
   For a substantive next advance target, require direct-byte C/B median
   CPU <=0.85 and robust improvement on CPU/wall. Also require C/A direct
   median CPU <=0.85 and robust improvement to establish net benefit vs
   f95. Report the other primary workloads without hiding slower cases;
   reject if their C/B or C/A medians worsen by >3% on CPU or wall, or
   individual mixed regressions exceed the relevant same-arm noise bound.
   These are proposed bounded experiment thresholds, not a production
   language-wide performance claim.
5. A missing host, failed controls, noisy samples, or insufficient speed
   is a hold. If accepted, preserve artifacts/digests and raw data in a
   separate receipt, then reconcile source to current integration base and
   independently qualify realistic list/text, startup and ≤3% broader
   non-regression, plus actual native/reference suites before any promotion.
   No automatic production merge or combined patch stack.
