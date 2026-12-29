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
