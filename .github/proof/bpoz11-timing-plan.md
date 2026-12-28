# Exact native hosted timing diagnostic (not a production sign-off)

The historical BPOZ-11 qualification receipt used 512 interleaved samples
per population after 64 warmups, with a Welch absolute-t threshold >10.
Its old AEAD input classification, iteration accounting and degenerate
population treatment were defective and are explicitly retracted. Current
source 479b395 fixes those contracts, and native helper tests passed both
architectures. The current qualification plan requires quiet native
1 and 8 iterations per sample, 512 per population, four complete finite
rows (three actual fixed-vs-varied-secret screens, one same-input SHA
repeatability control). No formal dudect or security proof follows.

Use the exact previously statically verified native executables from
current-source proof run52244554668, archived ZIPs under evidence
commit 96fa574. The source is not rebuilt and no provider, toolchain or
pin is changed. The prior archive digest, all35 original manifest entries,
source/workflow/architecture identity, executable digest and native static
ELF headers are validated independently before execution. Current locked
QA image is built first, exactly the pinned source Dockerfile, and no
network/build accesses occur in the read-only measurement container.

One native hosted architecture at a time. The controller selects a
quiet-looking guest CPU and a topology-distinct monitor core, using an
eight-second settle and two-second read-only guest idle window. It pins
itself to the monitor, each measured child to its sole target CPU and
checks actual live affinity. Declared pre- and per-run admission controls
are guest CPU idle/sibling activity, zero steal, target non-benchmark CPU
activity, no cgroup CPU throttling, child CPU/wall ratio ≥95% and bounded
involuntary context switches. Every run retains the raw process stdout,
stderr, elapsed CPU/wall times, full guest CPU accounting, cgroup counters,
individual admission decisions and architecture/source/image identity.
If guest topology/counters/quiet admission fail, hold explicitly.

Five process launches at each batch size (1 and 8) are predeclared,
outer order shuffled with fixed seed0xb0f27. Each process's unchanged
harness internally balances the populations exactly 512/512 and uses
pseudorandom paired order from its fixed synthetic seed. This is a
repeatability design, not independent cryptographic randomness or
different trace seeds. No user/application secret or real nonce is used.
Per-mode/operation/arm process-mean pairwise relative drift must have
median ≤5% and max ≤10%. SHA same-input control must remain stable.
Complete all declared attempts; no outlier removal, favorable reruns,
adaptive cutoffs or statistical pooling. Every partial/threshold-failed
report remains raw. The current program does not print individual
sample arrays; raw per-process aggregates and OS metadata are retained
without pretending to have individual traces.

An admitted result is only **ADMITTED_HOSTED_BOUNDED_SCREEN_PASS** if all
10 runs and all16 same-arm repeatability controls pass, with no admission
waiver. If any admission/noise or screen fails, report the exact hold,
including possible signal rather than proclaiming absence of leakage.
No CPU host settings, frequency controls, scheduler policy or sibling
state are mutated. Affinity and guest counters cannot establish
exclusive physical CPU ownership or hypervisor noise/steal visibility.
Even an admitted hosted result is limited diagnostic evidence; formal
dudect, constant-time proof, independent security review, owner sign-off,
and any specifically required physical quiet-deployment timing remain
separate holds. Do not use a positive bounded result as a security claim.

Expected resource bound: one native runner at a time, prior exact binary
reuse (no Zig or Rust compilation of crypto), pinned QA image setup
before measurement; typical timed work seconds to a few minutes, strict
30s timeout per run, 25m per native job upper bound. Output includes
self-controls, exact binary/image provenance and SHA256 receipt manifest.
