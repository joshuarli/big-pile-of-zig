# BPOZ-305 fresh scalar byte receiver experiment

**Detached experiment; no reference or production change.** The failed
primitive global-store experiment is kept at
[a6477f5a](https://github.com/joshuarli/big-pile-of-zig/commit/a6477f5a13c5707e1dd1ce6a4bc3b870085391cb).
The successful functional counter controls but rejected OFF equivalence
are at [ff08874c](https://github.com/joshuarli/big-pile-of-zig/commit/ff08874c3a49159a613b6336cd29119d0ee0f995).
This next experiment is based on the four owned-text share/release pairs
and 25 dispatches per indexed byte item, not timing from instrumented arms.

Exact source `bcfdae70742cbef378dc1ec0f4cd8d16e503c0db`, tree
`95b79cb2f83279b82a184fcb752d523b438f6aaa` on frozen
`8dbf435a7395f410bd80535aa3b8144b60ff22da`. One lowerer change
(`lower.zig` blob `6d620636a46faaa6c2b9cfdd82d1da1279bc7cd8`) and a targeted
IR regression test. Evaluator blob `52217b7601a38eb3019f33b639be5fb0b649403d`
unchanged. Prior Int store candidate not included.

## Source lifetime and checkpoints

`lower.zig:6438–6444` evaluates/retains the receiver before its argument via
`preserveRead`; `lower.zig:3132–3149` reads a global into a new temporary,
not a global pointer. `preserveRead:5010–5017` likewise creates a distinct
temporary for an overwritten existing slot. The scalar string-op branch
at 6708–6713 unconditionally copied this fresh retained result again.
Restrict the change to named unguarded Str/Bytes receiver `source >=
existing_slots`, same not-narrowed type, and scalar byte length/byte-at.
Existing lexical slot, guarded optional/union unwrap and all other methods
retain their original paths. No pointer borrowing or refcount bypass.

At runtime `eval.zig:28438–28445` loads the global by share/store (or owned
worker transfer), retaining an actual Slot independent of the global.
Nested calls allocate a distinct stack range (`pushFrame`, 8453–8463),
`slotsOf` indexes by frame base (21451–21453), and only the popped frame's
slots are released (8504–8520). Signal hook capture swaps affect globals
only (26684–26688), not the caller's retained temporary. Receiver evaluation
and argument order stay unchanged, including alias/global mutation.
The deleted .copy is interior and has no intrinsic semantic checkpoint;
the original global load/preserveRead remains first, and no control-flow
opcode, explicit checkpoint, cleanup order, interruption rule, ABI or
IR encoding change is intended. The focused compiler test explicitly
checks the emitted receiver operand's defining load_global vs existing
local copy. Dedicated actual signal/deadline/TERM and raw diagnostics
controls must still pass.

## Exact qualification plan

Driver based on existing one-job native proof and shared executable
pathname envelope; old authenticated baseline and Rust-reference ZIP
reused. Only this source candidate (no counters or Int-store change) builds
once from pinned Linux x86-64 static musl graph with native-tests/ReleaseSafe
and controlled baseline stamp. Actual candidate products retained.
Run a single pinned package `test-focused` structural emitted-IR test, not
broad CI. Before timing, compare actual raw wire outcomes in both products
for length/byte-at, local receiver, optional unwrap, mutated global/index,
mutated local/alias, prior owned replacement, Str/Bytes valid/OOB/checker
diagnostics, hook mutations during index argument, deadline/TERM inside
index, and three byte-at/direct iteration/range sizes.

Separate normal-product preparation profiles (cache disabled) must show
exactly -1 emitted instruction in each standalone global length and byte-at
witness, -1 in Str length, -2 in the indexed byte loop, and zero change in
existing local, guarded optional, direct iteration and range controls.
No timing claim from profiled runs. Together the exact source-limited
change and focused emitted-operand test establish removed duplicate
copies, not inferred runtime counts from source alone.

Require all behavior, native IR and artifact identity controls before
timing. CPU/wall fixed balanced AB/BA and A/A/B/B on one initially >=90% idle
native runner CPU with no recorded steal; no timing from a busy VM, no
sample filtering/retry and same predeclared 5% same-arm CPU noise cap.
Report raw observations and wall ratios separately. Only an effect in
every mixed pair exceeding observed same-arm noise admits a robust CPU
benefit. No broad qualification or promotion from hosted evidence alone.

## Actual run 52443247896: IR/behavior passes, performance HOLD_NOISE

[Run 52443247896](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52443247896)
at exact driver `c005cef42cef3df1e97387922e24e32f6d1112fb`. Exact
uninstrumented candidate product build succeeded. The focused source IR
test completed 20/20 build steps and 3/3 tests, not full suite. All
24 actual behavior pairs (48 arms) have matching raw status, stdout
and stderr at the same executable path and satisfy expected outcomes:
receiver/argument order with Bytes and Str global mutation, local mutable
alias and prior owner retention, optional unwrap, repeated owned
replacement, checker error and OOB, hook mutation during argument,
deadline/TERM, and the byte/range cases. All eight actual paired prep
profiles verify the expected emitted-IR count delta:

| Profile witness | Baseline → candidate IR instructions |
| --- | --- |
| global Bytes length | 12 → 11 |
| global Bytes byte-at | 20 → 19 |
| global Str byte length | 12 → 11 |
| indexed byte loop | 43 → 41 |
| existing local receiver | 22 → 22 |
| optional receiver unwrap | 54 → 54 |
| direct byte iteration | 28 → 28 |
| range-sum | 29 → 29 |

The native focused operand test proves global scalar op uses its retained
load_global slot while existing local scalar op still reads the copied
slot. The profile count delta independently establishes actual candidate
emission, not merely a predicted change. On the indexed loop, this removes
two interior copy operations per body iteration, without losing the first
retained snapshots. Together with exact old counts this explains why two
of four refcount round trips and associated dispatches are structurally
unnecessary; no hardware counter/time-per-op claim.

Artifact identity independently re-read and verified:
- Actual receipt ZIP #18112018631: 24,165,766 bytes, 427 unique members,
  SHA-256 `c433c5d80f72603d3bb17a3ff2ee83759dc054400793352f51073f298374ef12`.
- Actual candidate executable ZIP #18113965694: 53,557,119 bytes,
  SHA-256 `8c52a7ee5198366f95669732c40c743e7db2f8114bead81513ec0119737e8069`.
  Independently authenticated CRC, exact recorded source/tree/target/stamp
  and each ELF SHA: zxsh
  `2b3ee8487491139306e95d9e0860cae8013a22a009903035f4ae3e58a2cff085`,
  zxsht `8f63ae9e92051f33b8b3a2828e87a0292e95b802f4c429f2315bc953593695c9`,
  helper `9260da7ad67f37372f353c6f6bd862ea98639eed0d60a60097d3cba3137a4e27`.

Actual fixed exploratory run evaluated 72 timed observations from the two
uninstrumented products; every raw timed output matched. Independently
recomputed pair order/CPU/wall observations, medians, same-arm noise and
admission from individual receipt files. CPU 3 pinned, initially 99.667%
idle, loadavg 1.21/1.25/1.10, zero observed steal, but one hosted VM only.

| 262,144-item case | candidate/baseline median CPU | median wall | mixed CPU min–max | max same-arm CPU noise | disposition |
| --- | ---: | ---: | --- | ---: | --- |
| indexed byte-at | 0.911386 | 0.911402 | 0.906626–0.926422 | 5.1587% | noise gate missed; promising |
| direct byte iteration | 1.014366 | 1.014361 | 0.977891–1.042346 | 3.8207% | admitted, no robust improvement |
| range sum | 1.015862 | 1.015841 | 0.906481–1.042516 | 5.1184% | noise gate missed |

All four indexed mixed CPU ratios were favorable (0.913171, 0.926422,
0.906626, 0.909602) and each exceeds the **observed** noise envelope
(1/1.051587 ≈ 0.950944, even worst mixed 0.926422). But the predeclared
5% maximum same-arm admission threshold is exceeded (one baseline A/A
pair 1.051587), so the strict result remains **HOLD_NOISE**, not a
qualified speedup. Wall shows the same directional result. Direct
byte/range instruction count controls are unchanged and no meaningful
change is established on them.

**Keep candidate held; no rerun for a more favorable noise sample.**
The previous Int-store hypothesis did not show a robust benefit; this
source-limited receiver change has a substantially stronger directional
signal and actual IR/lifetime evidence. Future independent quiet
deployment-host qualification may test these exact source/product
identities; don't relax this existing gate or combine speculative
changes. No canonical pin, main or consumer changes.
