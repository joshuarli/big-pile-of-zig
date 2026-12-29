# BPOZ-305 bare entry scope experiment

**Detached experiment only; reference and production unchanged.** The old
Int-store experiment is held for noise; the fresh scalar byte-receiver
experiment is a promising HOLD_NOISE at
[26cd374c](https://github.com/joshuarli/big-pile-of-zig/commit/26cd374c7613b515c2c87c8a2efa767df1f8dc51).
No rerun, no combination of patches.

The exact diagnostic measured eleven dispatches per item for direct byte
iteration and range summing alike, each with one `scope_enter`, one
`scope_leave` and no text ownership traffic. On the uninstrumented frozen
baseline each cost about 260 ms native CPU for 262,144 items, indexed byte
access about 584 ms. The common general scope unwind, rather than a
byte-specific primitive, is the next isolated lever.

## Exact source and equivalence argument

Candidate `1aeb6dde45e51b41318f24c4ec010d14d9004ebe`, tree `f59f0a931c5c3620aab03949e4b49c8dabfbf471`; sole change
`apps/zxsh/src/eval.zig` blob `aed666f887cfa1218db052ca8c255a5b67a68236` on frozen
`8dbf435a7395f410bd80535aa3b8144b60ff22da`. No opcode, IR, checker,
stop checkpoint, reference pin, lowerer, ABI or other source change.
The candidate helper is invoked only on a scope event, after the existing
instruction checkpoint, from the same `driveLocal` event loop.

- A scope event with no value/result, no transfer/return/failure, one
  entry frame at cleanup base zero, no unwind, and exactly two unlabeled,
  host-free scope markers means `inBlock` is true before popping the
  inner marker. The old `beginUnwind` appends a record (no failure),
  the old step pops exactly that marker, `endBlock`/activities/release
  have nothing to do, then `endBlocks` writes an empty diagnostic and
  removes the unwind. The helper preserves the pop, note and empty writer
  call exactly. It does not skip any `runInstructions` preamble.
- The first possible allocating append is deliberately not bypassed;
  capacity must already be nonzero. Any ambiguity or nonempty cleanup,
  contexts, root actions, labels, host resources/handles, streams,
  outer recoveries, deferred work, parent/caller, worker, trace,
  coverage, stats, hook registrations, active/pending hook or stop,
  deadline or errors causes canonical fall-through.
- Asynchronous shutdown after the scope event is rechecked by the guard;
  if it is visible the old unwind runs. Otherwise neither path changes
  the next ordinary checkpoint. No altered cancellation policy.

## Fixed controls and native observation

One actual uninstrumented x86-64 musl ReleaseSafe graph build of candidate,
against archived and independently authenticated frozen baseline
artifact 18027959571 (53560994 bytes, SHA256
`17ecf9b601db66ce650fc5c03c6a0227ca3723ae9636e4279becabc65e6f1741`),
and exact reference artifact 17962940897. Reuse the frozen source build
envelope and version stamp. Candidate product digest and actual source
identity are independently recorded and both products retained on failure.

39 ordinary case pairs include previous named receiver, allocation and
semantic controls plus ordinary/transfer loop exits, root and error cleanup,
nested/value scopes, return/defer order, deadline, worker, stream,
labeled context, tempdir/environment, held fs-root and TERM with/without
handler. In-memory execution of the exact frozen baseline verified
14/15 added cases at preparation time; tempdir alone was unavailable
on the read-only local host and explicitly requires the disposable native
fixture. A traced loop verifies its ten real events after normalizing only
top-level timestamp/duration fields, and test coverage has both the
admitted scalar positive and previously demonstrated exact negative.
All compare using the same hardlinked literal executable path, same source
path and exact exit/stdout/stderr. Coverage raw artifact and trace raw
events preserved; each actual profile for selected ordinary controls must
report unchanged function/instruction counts.

Only when all 42 pairs pass, one sequential run with fixed 4 AB or BA
pairs, 4 AA and 4 BB per workload (indexed byte, direct byte, range)
measures CPU and wall; native VM preflight >=90% idle/no steal and
same-arm maximum 5%, no retries or filtering. Fail-closed noise is a
hold, not a qualified gain. No full native matrix and no reference
promotion. The same rejected measurement is not rerun.

Activation is one named branch `dot/bpoz305-bare-scope-proof-activate`,
otherwise inert. No further build unless independently authorized.
