# BPOZ-305: conservative scalar tracelet recognizer experiment

**Inert source experiment; not linked to the evaluator. No new timing,
application product, release, or reference change.** Base 41da9ed14ce32cef9a22068d332bbcdfc0dc22c2, tree
07629f1ebc23df7f44632adf93790123f456c541. The only code addition is
`apps/zxsh/src/scalar_plan.zig`, exact blob
bffc82d9847960a7e42c6c66ef3cdbbff1553888, SHA-256
7f17c1ec2a4c21c04eba531eb13b7af57f2c8b4a21e4227781851a5943dc8295.
No existing source, workflow, cache schema, public IR or evaluator path
changes. This is not a D1 or prior micro-optimization combination.

## Evidence for the experiment

Existing actual counter artifact 18109463204 (run 52434792043, bytes
52,624, SHA-256 35db6b11e9a49209435fab4ec6c0b9d70676010f6209f709695c647b9236c1a1)
was independently read, all 191 member names unique and CRC valid. Each
64/4096 ON repeat agrees exactly. Per-item slopes:

| Fixture | Dispatch / stop and worker queries | Owned-text share/release | Notable source operations |
| --- | ---: | ---: | --- |
| Indexed byte-at | 25 each | 4 / 4 | 6 global loads, null test, branch, unwrap |
| Direct Bytes iteration | 11 each | 0 / 0 | compare+branch, byte get, scope, checked global update, step+jump |
| Range summing | 11 each | 0 / 0 | same scalar structure, in-place stride add |
| List comprehension / concat | 10 each | 0 / 0 | existing singleton reuse and extend, no per-item fresh singleton or COW |

The instrumented feature-off text did not match the old binary exactly;
these are descriptive counts, not causal timings. The earlier native
empty-scope experiment 1aeb6dde had 42/42 exact control pairs and 13/13
unchanged IR profiles, but run 52447683578 was HOLD_NOISE, not a result to
combine. The later D1 linked unit d8059fcd, run 52682498144,
retained identical generic report counts 18/5/5 and passed three named
and one anonymous test, but was not a product or timing qualification.
No prior candidate is promoted here.

Current `lower.zig` blob 65212b11f63c165c96d4bf8209ec7c1148a84a62:
the loop lowering around lines 4094–4155 and global compound-write sequence
around 3790–3890 generate the existing typed rows. Current `eval.zig`
22db2168450b118ac38a13b0fc209689aad1bfd4 has the generic instruction
boundary at 27538 and returns the ordinary scope event at 28741.
`ir.zig` d9291f818e9e2ae2e08e9eb478828042a70813b0 already carries
static local/global types, original code, source spans and checkpoints.

## Small initial design

Recognize only three exact motifs in a plain entry function: Int
comparison+branch (fallthrough true, forward exit false), checked Int
global load/add/store with the original write-check row, and in-place
Int cursor increment or stride add+backward jump. The plan borrows the
original immutable verified rows and their PC; no generated second IR
and no serialized plan. Disallow unclassified control-flow forms in that
function, branch or jump into any motif interior, nonplain scopes,
calls, worker functions, tracing metadata, dynamic/optional/nonexact
types, unrelated aliases, missing checked spans, and invalid range
bounds. Ordinary byte reads and optional fallback operations remain
canonical. Runtime observation rejects foreign/uninitialized globals,
unexpected actual slot tags, nonplain context, and even a known checked
overflow. That preflight does not prove a future instruction safe.

This is a conservative structural recognizer, not a second verifier.
The small inline tests use hand-authored fixture-*shaped* IR from
actual lowerer motifs and counter inventory, not executable verified
programs. No claim that a real lowered program selects the plan until
the next separate gate.

## Actual isolated native unit

Exact pinned Zig 0.17.1 archive SHA-256
ad95fc0936d90300fbedd1f58afc65ff58bc1a51b14b15dc5e9354eacf4ad335,
compiler SHA-256 54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35.
Only the four original source dependencies were materialized from
the exact base; all Git blobs independently checked before compilation:

| File | Git blob |
| --- | --- |
| ir.zig | d9291f818e9e2ae2e08e9eb478828042a70813b0 |
| types.zig | 3c0a3dbd8af8b3bb9e9d7121c6e15e1ae8dfca20 |
| source.zig | 060555f25856acf3a21b6f0733771bf4fb2c5168 |
| ast.zig | d02466868c6cd583533455c98a1efe6ecf7434ce |

An isolated native host ran `zig fmt --check scalar_plan.zig` and
`zig test scalar_plan.zig -target x86_64-linux-musl -O Debug --test-filter 'scalar tracelet'`.
Both passed. Final actual native ELF64 x86-64 executable (no interpreter,
no DT_NEEDED), bytes 15,094,881, SHA-256
104b0cec9e2b0ea681d87a20aa572f46962b7f6f9a655ecfa8bc22bd31b055b1.
Exact emitted terminal result:

```text
1/5 scalar_plan.test.scalar tracelet direct and range motifs retain every original row...OK
2/5 scalar_plan.test.scalar tracelet indexed optional operations stay canonical...OK
3/5 scalar_plan.test.scalar tracelet refuses middle entry and unsupported control or aliases...OK
4/5 scalar_plan.test.scalar tracelet dynamic admission refuses foreign or uninitialized global, tags, overflow and context...OK
5/5 scalar_plan.test.scalar tracelet recognizes only unchanged group shape, not open execution state...OK
All 5 tests passed.
```

No new application build, timing, device, signal/deadline, network or
coverage execution. No workflow activation or production integration.

## Next gates (coordinator review, after coverage ownership clears)

1. On then-current source, independently prove the recognizer admits the
   three actual lowered, verified fixture programs, not the manual shape
   alone; if it does not, stop and diagnose rather than loosening rules.
   Obtain actual logical count and proposed front-dispatch count. Target
   for direct Bytes: 11 original logical rows, 6 front dispatches
   (three recognized groups, three canonical one-row/event boundaries).
   No speed estimate follows from that count.
2. Only after that gate, integrate a transient sidecar lazily once per
   verified region. Do not scan the function per iteration. Use an
   observer over actual Machine slots, not a copied slot array; obtain
   global owner/initialization from actual Machine. The existing generic
   evaluator remains authoritative for all other instructions and
   contexts. No altered signal/deadline/worker or trace/coverage policy.
   Execute the original boundary operation and update the actual PC
   before **each** original logical row, retaining exact scope events,
   source locations, global owner, captured-write check, outer assignment,
   ownership transfer and checked arithmetic. No unboxed accumulator
   held across a boundary, skipped check, or substitution of a later
   observation for an earlier one. Revalidate the context/tags at each
   logical row, and deopt at that exact next original PC if it changes
   or if the boundary produces any event. Trace/coverage and ineligible
   contexts use the unmodified canonical route.
3. Compare exact paired static-musl products, 42 prior behavioral controls,
   13 profile IR-count controls, raw trace and coverage, and additional
   overflow/bounds/initialization/alias/global-write/empty/range-stride/
   loop-transfer negatives. Count every original logical PC, boundary
   and canonical event in both arms; only front-dispatch count may
   decrease. Exact behavior and no new protected outcome loss. No
   release acceptance is implied by focused correctness.
4. No timing is authorized by this receipt. If separately authorized
   after independently qualified correctness, the existing predeclared
   72-sample AB/BA/AA/BB native quiet-host plan, same products and inputs,
   no filtering or retry, with <=5% same-arm drift and all mixed pairs
   beating its admitted bound. Target material improvement, >=20%
   median CPU for direct/range and >=15% indexed, while preserving
   matched cold/unchanged and actual cut/concat consumer measurements
   within 3% admitted noise. These are proposed acceptance targets, not
   measurements or existing promotion criteria. If recognition,
   logical-boundary equivalence or robust product timing fails, HOLD
   instead of combining earlier rejected micro-tweaks or changing
   semantics.
