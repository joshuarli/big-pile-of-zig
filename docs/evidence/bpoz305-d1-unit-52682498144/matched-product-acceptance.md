# BPOZ-305 — D1 matched-product acceptance (inert)

## Scope and authorization

D1 is a tested experimental evaluator specialization, not a shipping decision. The exact
native source-unit experiment is `d8059fcd201d569e036fe06de52376134135c7f6`
(tree `0505aae945872310b03c66cb45ee151fd42f5b17`), compared only to its
existing C baseline `41faf33292d3c0f9c9ff29e286985e30f026b40b`. An actual
one-root static AMD64 native unit binary (SHA256
`e851db5e311557615e266217428cad00b0c0ab9a880d96d9dae56a25ff808515`) completed
all four exact rows: generic report/failure state, allocation/nonlocal declines,
source programs, and the single anonymous import. Three structural receipts
are 18/18 reports with16 specialized, 5/5 with3 and 5/5 with3 (22 total of28).
The original workflow 52682498144 remains red because the receipt validator
confused root module options with dependency module options; retained artifact
replay admits exact results without another execution. See the adjacent
`receipt.json` and untouched focused archive.

This is structural eligibility on small controls, not elapsed time, CPU, allocations
on a large program or a production gate. D1 guards might cancel the savings.
The historical matched three-arm run 52671620457 had zero timing pairs and
held on visible SMT sibling idle 83.9%, below 90%; no performance conclusion.
Do not launch another shared-host retry, choose a different core after seeing
noise, or use Threadripper as a hard prerequisite. Use an existing authorized
genuinely admitted native AMD64 environment; stop before timing when one
cannot be obtained. No active workflow or build/timing run is implied here.

## Freeze exact matched products separately from timing

Reuse the existing product graph and archive identity contract from proof
`f1493960289cb7e87e10b13dcf5dfadd7fd80e03`; toolchain Zig 0.17.1 exact
locked statically linked Linux musl target, ReleaseSafe,
`x86-64-v3+aes+pclmul+adx`, `native_tests=false`, same canonical b293
reference/release workflow inputs. Before building, inspect C/D source diff and
confirm only evaluator experiment and proof/test files differ. No verification
unit binary, instrumented timings, or effective shipping profile change.

For the next matched three-arm *driver mapping*, preserve the old A product
(A=archival baseline `f95f0d4047e7d72aabe1813d836346b7701e498c`, artifact
18150893484, ZIP SHA256
`443ed5c233e686e4986540a1f71564347d391ed0c79bc05545b2178048119901`).
Map B to the old C product (B=exact incremental comparator
`41faf33292d3c0f9c9ff29e286985e30f026b40b`, artifact18160036316, ZIP SHA256
`c0a2f0e6ec83029ab7a904b82dc59fcf52dd09afde339cc44a7eef412d16957d`).
Map C to the new D1 product (C=`d8059fcd...`, artifact and all hashes
**UNBUILT/UNBOUND**). Thus BC measures D1 alone, AC measures combined
incremental changes, AB tracks old comparison movement. Preserve earlier
B=8c45 archive and raw HOLD receipt unchanged, do not conflate arm names
between experiments. A/B unchanged fixture/comparator locks; if either original
artifact genuinely expires, rebuild both and D uniformly under the same
pinned graph and bind the fresh receipt before unsealing timing.

Candidate must first have exact complete static triplet + ZIP/TAR inventory,
SHA256 and mode receipts and no unexpected archive members. Bind actual
source and tree, compiler/archive hash, full compiler argv/profile, artifact
ID, size and digest, every member in both archives, independently verify
ELF class/machine/no INTERP/NEEDED and pre/post identities. Request one candidate
product build only after owner/coordinator reviews prerequisites; this plan
does not authorize a graph. No release tag or package upload.

## Correctness before any report of speed

Existing frozen control archive18158917484, SHA256
`d76fc6477df6fc6ff8f5aef1c8b7df363e8f9e9659ea7dfd56d27fadddc08da9`,
488 members including the original three workloads and source hashes.
Retain all original 45 script +6 structural (51) and 43 script +5
structural (48) predecessor receipts. The old archive is not proof of new
candidate behavior. Freshly run the same 45 exact scalar-corridor scripts
and six structural controls against the precise candidate and B baseline
(using test-only compilation for machine instrumentation where necessary,
not the measured product); check statuses, stdout, stderr, trace/coverage,
owned cleanup, workers, stream/defer, fail, return, break/continue, deadlines,
TERM and OOM. Retain all identity comparisons, exact failing diagnostics,
and test source hashes; no generic skip or expectation change. Replay the
full old chronological controls and 13 unchanged profile IR controls where
applicable, proving no IR/cache or semantic changes. The exact four D1
native source-unit controls have already executed, but repeat only when
source changes. A product-comparison control failure terminates before
any timing. No separate timing calibration from a nonidentical product.

## Serialized native timing, fixed schedule, unchanged gates

Reuse existing exact controller and lock schema:
- `.github/proof/bpoz305-matched-three-arm.py` blob
  `ac4be92ac0cff9e00efd9817aed402c8b2e9c942`, SHA256
  `6118fe73dcb8c3a278921ae9a621c8a23ff2d9632ac4d5774d925869bdbd0ec6`.
- `.github/proof/bpoz305-matched-three-arm.lock.json` blob
  `67f6fe3075a9ab9dccef1ff49b5c01f40b6b2e7b`, SHA256
  `1a2c94cc533c4f3dce29390f30f710ed4b752216d4461f15d886b726f6518972`.
- Pin the same exact OCI fixture
  `oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f`.
  Rebind only arm/manifest records to new product and mapping, no gate
  changes. The source-level controller itself continues to require strict
  native Linux, exact pinned inputs, same product executable and every
  expected status/stdout/stderr on each measured sample.

The nonadaptive controller picks the first eligible CPU before observing
idle counters, binds exact process affinity, requires ordinary native
UID and pidfd wait; measure visible SMT sibling accounting, no stealing,
no cgroup throttling and stable governor. Exact two-second idle gates
before one excluded warm/preflight per arm/workload and before timing,
both >=90% idle on all visible siblings. Per sample sibling busy <=10%+2
ticks, selected residual guest busy <=2 ticks+5% of elapsed after subtracting
observed owned child/controller CPU, clean affinity and cgroup counters.
No claims of physical exclusivity from guest telemetry alone. Require
native host/scheduler/affinity/load receipts, no overlapping lanes in the
measurement interval; if any hold occurs, return the exact bundle and stop.
No retries just to obtain green. User may choose to run a pinned bundle
on a quiet native host; no particular machine is mandatory.

Fixed four rotated rounds, three existing workloads and six pair types
AA/BB/CC/AB/AC/BC = 72 pairs/144 samples (no discarded rows or adaptive
reorders), CPU and wall metrics, all intermediate raw samples. Keep the
same 262144-byte and range controls with source/stdin/output digests:
- byte-at source6f28d2a0fa521b7da078dd7e6dfac66a5c7f9e6679b3f120e52e9132b4d2ef1e
- byte-iter sourceac11409c73d93d1db9a2b6d66e68b709210f2ce7863630c010d0f531bfad0b2f
- range-sum sourceb5edd2bd3e191bf064a0abd96bc767deb0add49e5da07fb36edaf5d52127eeda
- byte stdin1bc885f9caaae4f08008064629910ba0c04e058d0e5d784e923cd8cc84dd9dde;
  range stdin empty; all output empty, status0.

All six same-arm metrics per workload must have max drift <=5%; for
AC and BC direct-byte CPU median <=0.85 and every pair improves beyond
same-arm noise bound (runtime and wall robustness required). Other two
primary workloads median <=1.03 and no ratio exceeds 1+same-arm noise.
Do not relax the older ambitious direct-byte gate to claim a D1 win:
BC is the isolated causal test. If the effect does not meet the existing
gate, retain a bounded hypothesis rejection and effect/noise receipt, do
not promote or reinterpret structural contraction as time savings.
Preserve every host counter, chronological pair and raw artifact identity;
independently recompute results, and report HOLD_HOST, HOLD_NOISE,
HOLD_CONTROL or HOLD_EFFECT honestly. Even bounded matched effect is
not shipping permission. The wider performance frontier and current
integrated semantic product remain separate; BPOZ-342 experimental
release hold unchanged.

## Next decision

Only after a genuinely admitted host and a successful exact matched-product
comparison is there evidence of speed under these bounded workloads. If
D1 fails its effect gate, stop incremental tweaks and retain the source
experiment and exact unit evidence. No timing run, product build, workflow
activation, release or canonical change was made by this plan.
