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


## Observed native result: HOLD_NOISE (no promotion)

Exact [run 52447683578 / job 162245842819](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52447683578/job/162245842819)
built the candidate on the pinned actual Linux x86-64 musl fixture.
Both archived ZIPs were independently downloaded, length/digest, member
uniqueness and CRC validated; all three exact product byte hashes were
independently recomputed, static ELF machine/absence of PT_INTERP checked,
and musl startup symbol names checked for zxsh/zxsht.

- Receipts artifact 18115006928: 53,727,695 bytes,
  SHA256 `c2e75a114bdb982e4ab3ea802fbf23a2154994d9081946dfb6b308ff731bd5f2`,
  565 members (includes actual common hardlinked tools).
- Candidate products artifact 18114546822: 53,561,243 bytes,
  SHA256 `92e509f9c69711a4d5be11214c8bd477e54ef13a26a8a92f8ba3d99a3c10f1fe`.
- Actual candidate zxsh `0852478f1d794680e61fb76b5d606a85e17b03359c8ccc6db38c3533f376b58c`,
  zxsht `56f9b1945ce0f44f45a5e942db1873d07a8925c05df10dc1dea09e75c3a70db2`,
  helper `c3bf603ef0cb2ccab25cf070ed1c362ad23646129a280ac19fb9dad0bf052b83`.

All **42/42 exact behavior pairs passed**, including the actual tempdir
cleanup, owned fs-root, environment, every cleanup/transfer/return fixture,
TERM and hook, worker and deadline. All **13/13** selected prepared profiles
have identical IR function/instruction counts; in particular indexed-byte
43->43, direct-byte 28->28, range-sum 29->29, nested scopes 66->66 and
worker 50->50. Raw trace returned 9 and all ten events agreed modulo only
the two declared time fields. Coverage positive passed with identical raw
coverage JSON; the unsupported negative preserved exact status 2 and no
coverage artifact. These are bounded control results, not a full suite.

One fixed uninstrumented native timing collection ran after preflight
idle 99.6656%, no observed steal. All 72 observations, individual output
hashes, AB/BA/AA/BB order and derived ratios were independently recomputed
from the actual receipt ZIP. Median candidate/baseline ratios (lower is better):

| Workload (262,144 items) | CPU | wall | max same-arm CPU drift | admission | robust |
|---|---:|---:|---:|---|---|
| Indexed byte-at | 0.955444 | 0.955456 | 7.1597% | held | no |
| Direct byte iteration | 0.933711 | 0.933820 | 3.6111% | admitted | no |
| Range-sum | 0.927305 | 0.927343 | 7.3906% | held | no |

The direct-byte iteration mixed ratios were 0.975544, 0.916324,
0.951098, 0.912690: median ~6.63% faster, but the weakest mixed pair
does not beat its 3.61% same-arm drift bound, so the predeclared all-pair
robustness fails even for that admitted case. Indexed and range workloads
failed the 5% same-arm admission; their lower medians are unqualified.
The observation step correctly failed HOLD_NOISE. No repeat,
combination, merge, canonical pin change or production claim.

## Handoff

Retain all three independent experimental source revisions (the Int
store was not robust, indexed receiver source removed two redundant
instructions and had promising 8.86% exploratory median CPU gain but
failed noise by 0.1587 percentage points, and this bare-scope experiment
is semantically encouraging but not robust). No extra shared-host build.
If later authorized to qualify on a quiet dedicated host, reuse exact
native product archive IDs, verify byte hashes/pin, use the same controller
with the same 42 control pairs and frozen 72-sample timing plan.
Do not combine until standalone causal effects and broader semantic
qualification are established. Further tiny scalar or dispatch tweaks
are not a demonstrated solution for the 5-6x direct-byte gap. Prefer
profile-supported representation/dispatch architecture work after the
reference blocker is resolved, not more speculative micro-slices.
