# D1 in-process unit-only gate (inert, no timing)

Exact experimental evaluator source `d9a762a635e61614cb3d312ba30c8126e44a3c8d`, blob
`9001749cfc9ff40d4bf77bcffcedd4bcb0ad4ac4`, based on C `41faf33292d3c0f9c9ff29e286985e30f026b40b`.
Only new change after 3f594346's implementation is test-only numeric
eligibility reporting in the source-program test. Pinned Zig AST checked
all 2125807 UTF-8 bytes with exit0. No linked D1 test.
The real test module dependency closure is broad (eval/check/parser,
host modules and the native packages), not present as exact C/D1 in
local clones. Workspace free ~2.3GB and /tmp ~24MB; a second product
graph or broad checkout/build under the parallel shared campaign is
not justified. Do not use a fake dependency or claim an isolated
model reproduces the evaluator.

## Independent review

The ordinary interpreter creates the real marker and advances its
actual PC before beginUnwind. The optimization is applied only at
the existing driveLocal unwind branch after its outer stage and
delegation checks. Its exact fresh .scope job/PC/marker guard proves
`inBlock` before popping (>=2 markers within the frame); the omitted
generic branches have no side effects for that precise case.
Retains ordinary append, endBlock, actual marker bookkeeping and
release, endBlocks including real empty writer call, and the unwind
pop only after success. After a signal arriving during the helper,
the canonical next PC still polls; nested-empty cleanup itself did
not add intermediate polls. A one-marker scope declines and keeps
the two reports/own-phase transition. Probe disable, early stop,
and synthetic failure seam are compiled only into tests; production
probe type is void and no canonical statement/coverage/trace/slot/IR
or cache changes are made. Actual machine tests compare same
real driveLocal paths. Guard misses are deliberately conservative;
a future measured slowdown/rare eligibility rejects D1 rather than
loosening them.

## Non-product local calibration actually executed

Pinned Zig0.17.1 executable SHA256
54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35.
A small separate native x86_64-linux-musl Debug test exercised the
same optional Str field literal, conditional test-only Probe Host
field syntax, and actual std.Io.Writer.Allocating empty write.
Two actual results pass; not a linked D1 test.
Source SHA256 758656a0c3f73468d630dfb83d12a91dbc09d987d1162d9b0c01f97b6b495bb7;
raw log SHA256 a86074c8c36748acfc55638cca27a9ebe9b502ab54eee72cbb35900b8d472d69.
Actual pinned Writer.writeAll empty bytes loops zero times; the
injected WriteFailed at shared endBlocks records an artificial state
transition, not an actual externally reproduced empty-write failure.

Same three small source program fixtures ran under authenticated
Rust b293 SHA f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc:
range source 76b737350ffe028236f0d931abe4bd1f23a814d2878e186100c2e5139347b9d2,
byte-iter 23853d9db173d48b29fed280c183fc047fdf5c12fcf671867982bde8926aa473,
byte-at efbbf72a64470f7c020fc1360a952646197b3adaa704de4703a741e026d25a24.
All exit0, stdout/stderr exactly empty; this only calibrates the
three test programs, not candidate eligibility or whole product.
Raw local fixture and primitive receipts are preserved separately.

## One exact, non-shipping unit graph, only on later approval

1. Checkout the source commit above clean in an isolated native AMD64
   checkout. Verify git source/blob identity and original app build
   `802756ea170d000abc2d8865d8b61e1e57733b4d`. Verify pinned archive
   ad95fc0936d90300fbedd1f58afc65ff58bc1a51b14b15dc5e9354eacf4ad335
   for Linux and actual compiler executable digest above. Use the
   existing launcher and source-native ReleaseSafe musl configuration;
   no alternative compiler or target.
2. Temporarily overlay only apps/zxsh/build.zig with proof file
   `.github/proof/bpoz305-d1-scope/app-build.zig` blob
   `b6c1e2e708f35017cd09caa5b8c49862141a953e`, exact overlay parent 925382dd.
   It adds one standalone `b.addTest` rooted at actual eval.zig
   with the same canonical dependency imports/options as the
   ordinary app. Three exact filters only, no test_paths option,
   no existing zxsh/zxsht/helper executable dependencies.
   Overlay passes pinned AST and fmt checks. Save base bytes,
   restore with trap after compile, authenticate clean source/tree
   and exact non-overlaid tracked-file hashes before/after.
   Use:
   `cd apps/zxsh && ../../zig build d1-scope-unit-build -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -Dnative-tests=true -Dsource-revision=d9a762a635e61614cb3d312ba30c8126e44a3c8d --verbose --summary all`.
   Require actual compiler log shows the one eval-root test compile,
   exact three filters, no zxsh/zxsht/xsh-test-helper executable
   build; if dependencies require test_paths or another broader
   product graph, hold for review rather than furnish fake paths.
3. Execute actual emitted `zig-out/bin/d1-scope-unit --seed=0x13579ace`
   natively, under ordinary non-root user, retain precise artifact
   hash/ABI, full raw stdout/stderr/exit, compiler and source identity.
   Required original selector names:
   - nested empty scope specialization matches actual generic report and failure state
   - nested empty scope admission preserves allocation and rejects nonlocal state
   - nested empty scope source programs match canonical evaluator

   These names are unique in eval.zig. eval.zig has no anonymous
   test; imported zxsh.zig contains one anonymous test (line18).
   First admission expects exact three named controls and the one
   compiler-generated zxsh.test_0, no skipped/failed or unknown
   entries. If actual anonymous discovery differs, preserve raw
   observed names and hold until source inventory reconciled; do
   not count a skipped/not-compiled named case as green.

   Source-program test emits actual numeric
   `D1_SCOPE_COUNTS case=<0|1|2> reference_reports=<n> candidate_reports=<n> specialized=<n>`
   from both actual paths. Require exactly one receipt for each
   index, identical report counts, 0 < specialized <= candidate
   reports, and correct assertion/output/status for each arm.
   Machine direct unit covers one/two/five actual markers and
   synthetic writer error at same canonical state; validates
   two vs one report counts, preserved outer action, cleanup
   and unwind state, PC and scalar payload, exact allocator fail
   before append, observer/worker/deadline/owned/top-action/label/
   signal/transfer declines. No synthetic report or eligibility
   substitutes for linked native execution.
4. This does not qualify shipping executable, performance,
   external signal/worker behavior or full archived workload.
   Before any timing or merge candidate, separately apply all
   prior 45 script/6 structural cases and exact artifact18158917484
   three large workload sources/byte input from design receipt,
   full native actual interruption/trace/coverage/worker gates,
   unobserved eligibility and matched product admission.
   No retry automatically, no new timing until quiet authorized
   host, no weakening BPOZ342 or existing release holds.

Status: source-only experimental implementation and inert
unit-only plan. No hosted activation, linked D1 result, performance
claim, source overlap, production change, or release.
