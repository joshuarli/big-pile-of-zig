# BPOZ-305: immutable three-arm dispatch attribution

**Inert, no measured improvement or production qualification asserted.**
This is the authorized native AMD64 guest-capacity adaptation of
`docs/evidence/bpoz-305-hot-cold-dispatch-hold.md`. The coordinator must
confirm BPOZ-342's diagnostic is finished and that no other timing work
overlaps before creating the sole trigger branch
`proof/bpoz305-matched-three-arm-native`. No reruns.

## Why this experiment

The real byte loop lowers to generic compare/branch/bytes_get, scoped
body, increment and jump. Historical bounded counter evidence identified
11 dispatches/item, including scope-enter and scope-leave; byte results
are unboxed integers, not payload allocations. The 8c45 scalar corridor
is already built, and 41faf separates the ordinary quiescent scope
dispatcher (868 machine-code bytes, 296B stack reserve, no probe)
from cold evaluator dispatch (157,174 bytes, 84,072B, probe). The old
8c45 dispatcher was 156,073 bytes, 84,184B and probed. This is actual
structural evidence; stack size is not a timing result. The previous
bare-scope experiment's 0.933711 median CPU and 0.975544 weakest mixed
pair failed its preregistered robust-noise gate.

The three arms (A canonical f95, B 8c45, C 41faf) isolate B/A scalar
corridor and C/B hot/cold dispatch, with C/A net effect. The immutable
lock contains independently downloaded, CRC-checked ZIP and tar
member inventories, exact bytes, digests, complete release manifests,
the same static-musl ReleaseSafe/native_tests=false/CPU profile and the
three original exact 262,144-item source/stdin/output receipts. The
separate existing 51-control B/C and 48-control A/B correctness evidence
is re-admitted; 9 real excluded warm/preflight invocations and every
timed sample must retain exact pinned outputs. No product build, changed
runtime source, novel gate, or substitution. Existing focused unit
proof remains separate. Original raw rejected structural report stays
unchanged.

## Guest admission and measurement

One ordinary-user Docker process uses the exact pinned existing AMD64
OCI fixture, no network, no added capabilities or privileged host
operations. The first permitted CPU is selected deterministically,
before measuring idle, and ordinary process affinity pins only the
controller and its own child. Visible SMT sibling topology and
counters must be available; guest observations explicitly **do not
prove physical-core exclusivity**. Two fixed 2-second idle checks
(before warm and before timing), at least 90% idle on selected CPU
and visible siblings, zero steal, zero observed cgroup throttling,
actual affinity, matching CPU flags and stable observable governor.
If a host gate fails before timing, stop; no selection of a better
core. Each sample records all raw per-core counters, sibling activity,
loadavg, pressure if visible, cgroup CPU counters, CPU affinity,
frequency/governor if visible, wait4 user/system and CPU/wall,
source/stdin/stdout/stderr/binary identities, context switches and
fault counts. Require no observable sibling activity beyond 10%
plus two scheduler ticks, unexplained selected-guest CPU busy beyond
5% elapsed plus two ticks, steal or throttling. The two ticks are
predeclared endpoint-accounting allowance, not a waiver of drift.
If a sample output is wrong, stop and retain it. No hidden filtering,
extra warmups, reruns, logging to measured program or emulation.

Use fixed 4 rounds, 3 workloads, 6 adjacent pair types each (72 pairs,
144 timed samples). Rotate round workloads and pair start positions,
mixed orientation AB/BA/BA/AB (similarly BC and AC). Require all 4
same-arm pairs per arm/workload/metric to stay within 5% maximum
symmetrical drift. Report all within-arm and oriented mixed pairs.
Robust improvement requires every mixed ratio strictly below
1/(1 + larger relevant same-arm drift). The direct-byte C/B and C/A
median CPU must both be <=0.85, with robust CPU and wall improvement;
other workload C/B and C/A median CPU/wall must not regress >3%, and
no individual mixed regression beyond its measured noise bound.
An invalid or partial result, host/noise/admission failure, or
insufficient effect is an explicit hold; no promotion from the
median or an idle-looking guest. The only non-hold result is bounded
matched-workload effect. Further real consumer list/text, startup,
broader <=3% regression and native/reference qualification would be
required before any integration.

Raw receipts from every attempted sample, host evidence, archive
identity and exact fixed schedule are uploaded always. No binaries
rearchived because the exact immutable original products remain
authoritative. This driver changes neither the canonical ratchet nor
the BPOZ-342 experimental release hold.

## Actual first run: HOLD_HOST before any timing

Run [52671620457](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52671620457) activated the exact reviewed driver `f1493960289cb7e87e10b13dcf5dfadd7fd80e03` once. All three prior products and 51 archived B/C correctness controls were admitted, plus 7 synthetic analyzer and 9 host-admission controls. The no-rebuild experiment correctly refused before warm-up: the selected CPU 0 was 199/199 idle ticks (100%), but its visible SMT sibling CPU 1 was only 167/199 idle ticks (83.9196%, below the predeclared 90%). Sibling counts are 2 user, 167 idle, 30 iowait; no steal or cgroup throttling. The interval is 2,000,783,795 ns and physical exclusivity is not established. The independent raw delta calculation agrees exactly.

Artifact 18207882564 is 17,900 bytes, SHA-256 `292464cda3c3e5b6465f2d925755e957233caf387b23d5f5ed0c0ebc2f9e8b9f`, with 31 unique checked members and passing ZIP CRCs. The raw host gate, original admitted archive records, fixture, manifest, controller exit 2, and refusal are retained. Companion JSON records every member's SHA and size plus the unchanged raw idle counters. There are **zero warmups, zero timed samples, zero completed pairs, and no speedup or regression result**. HOLD remains in place. Do not retry or change the threshold on this shared host; no runtime source, reference, release, or ratchet changes.
