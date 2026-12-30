# BPOZ-305: isolate canonical nested empty-scope completion

**Source review and implementation decision, not code or a benchmark result.**
The exact C source `41faf33292d3c0f9c9ff29e286985e30f026b40b` is the
comparison point; its evaluator blob is
`e41c35ca9b784976c2beb8688b547ec98c82540c`. The source-only predecoded
scalar leaf-loop proposal `889e0b80678ea1253fc539785c7ef9cbf42c02de`
remains a distinct later experiment. The matched A/B/C run
`52671620457` was HOLD_HOST, zero admitted pairs, SMT-sibling screen
83.9%; no gain was measured. The earlier matched diagnostic at
`d3ec47e33eef32675af1d3ba74b2ad95e52365aa` scoped the deficit to eval
(99.3–99.9% profile share, byte loops 5.395–5.989x Rust CPU, text/list
1.759–2.196x), not a causal allocation or dispatch profile.

## Independent intervention D1: accelerate one canonical unwind transition

Do **not** start by generating new loop bodies or eliding scope markers,
the unwind record, the potentially fallible writer, or any original PC.
Instead, specialize the already-created, fresh ordinary nested scope
unwind in `driveLocal`. This is useful for eligible ordinary blocks
regardless of whether their bodies were scalar, list, text, or some
future interpreter opcode. Do not apply it to observed, worker, resource,
deadline, or foreign-machine execution initially. It is not another
scalar opcode switch tweak.

The key distinction is visible in exact C source:

- `lower.zig` blob `65212b11f63c165c96d4bf8209ec7c1148a84a62`,
  `blockWithLabel` 3599–3608 emits an ordinary scope marker around
  each loop body. 4109–4157 selects a byte/list/text item or range
  cursor, executes body, increments and jumps. Thus an ordinary
  body can pay the cleanup driver cost on every iteration even
  when each marker has no owned activity. Count the actual events
  before asserting their workload frequency.
- `verify.zig` blob `fc906ff2c5593d6f5aa598425b3097ffbf6e3ef2`,
  `cleanupScopes` 534–564 ensures balanced scope depth and excludes
  leaving a frame marker; 969–985 verifies ordinary, value,
  transfer and return operands. It does **not** establish that a
  live marker is empty, and it does not make an arbitrary writer
  or allocator infallible.
- `eval.zig` `enterInstructionScope` 28010–28020 creates the
  real marker, allocation included; `leaveInstructionScope` 28022–28030
  constructs the exact event after PC advancement. `driveLocal`
  26575–26580 then calls `beginUnwind` 23382–23395, whose same
  allocator append must be preserved even in the optimized arm.
- At the start of generic unwind handling, 26031–26048, the fresh
  job is in .blocks. `inBlock` 23262–23267 counts ALL scope entries
  in the frame-local cleanup suffix, not just the current top.
  For >=2 markers (`inBlock==true`) the early `endBlocks` call and
  own-cleanup transition do not run. For exactly one marker they
  DO run before pop. This means the nested case has **one**
  `endBlocks` call after marker pop whereas the one-marker case
  has **two** (before and after pop). Never unify those cases as
  "empty only".
- In the nested path, 26073–26133 sets `scope_prepared`, pops the top
  marker, calls `notePoppedCleanup`, `endBlock`, resets
  `scope_prepared=false`, releases it through `releaseCleanup`, and
  marks done. 26197–26220 calls `endBlocks` and pops the unwind;
  the successful plain scope mode continues with no failure payload.
  `endBlocks` 23234–23238 always calls
  `self.host.err.writeAll(job.blocks_met.report)`, even if report
  empty. Keep the canonical call and its exact ordering; don't
  assume a specific std.Io.Writer implementation.
- For a proven hostless, unlabeled marker `releaseCleanup`
  4485–4509 calls `releaseActivities` 4319–4347 with an empty host
  list and changes no ownership. Keep calling those helpers.
  `notePoppedCleanup` 8817–8827 leaves label count intact. In
  contrast the generic driver can close resources, schedule actions
  and modify recovery state; none of that is licensed by a mere
  "scalar body" assumption.

### Narrow admission, implementation and error-state contract

Keep `driveLocal`'s original outer beside-stage/delegation checks.
At the top of the existing eligible unwind branch (26035),
before copying the large generic Unwind into a working value,
attempt a helper with the actual top job by reference. It should
return declined without mutation for every unproven case. Require:

1. A single pristine, inactive/unheld `Unwind` of mode .scope,
   owner exactly the current frame and base exactly frame.cleanup_base.
   Exact leave value/result both ir.none, no failing/transfer/return.
   The old advanced PC identifies one verified .scope_leave with
   `b=0,c=0,d=ir.none` in the actual function, not an arbitrary
   synthesized Step. Require the original fresh phase, recovery,
   report, captured payload, action, interrupted, `with_error`,
   `scope_prepared`, and error-base fields to agree with the
   `beginUnwind` initializer. An already-progressed unwind declines.
2. Top is the actual .scope within that frame's cleanup suffix,
   .label=null and .hosts=null. There must be at least one other
   .scope below it but above/equal to frame.cleanup_base. Prove this
   by bounded scan backwards until the second marker is found;
   this Boolean equals existing inBlock for .scope, including
   outer defer/context entries. No cached mutable-depth field yet.
   Scope depth one, any top action/context/resource/stream, label,
   or malformed frame/PC declines, without mutation. Do not pop
   frame scope or match a lower marker.
3. Conservative machine admission from C's `hotScopeAllowed` and
   `scalarCorridorAllowed`, except the expected single unwind:
   no active hook, worker, inline caller, foreign/delegated/module
   execution, trace/coverage, virtual clock, deadline, owned host,
   pending recovery, signal/cut/return/parallel/labeled state.
   Explicitly decline a stopped/handled/escalated machine and
   primary OR escalation observed before this helper. That is
   only an admission observation; any later arriving signal keeps
   existing canonical cleanup's no-intermediate-PC-poll semantics.
   The next original `step` still decides interruption, without
   any deleted logical polls or new shortcut stop.
4. Mutate only after all guards. Set scope_prepared exactly as
   canonical empty nested path would, pop the actual marker,
   perform notePoppedCleanup, endBlock(&job), reset scope_prepared,
   then releaseCleanup(marker), endBlocks(&job), and pop this
   unwind on success. Preserve the live job and actual helper
   error state until the fallible operation succeeds. In
   particular: beginUnwind OOM has already returned through the
   original caller with advanced canonical PC and marker retained;
   an endBlock/endBlocks error keeps the canonical progressed
   unwind/marker state at that precise operation. Do not make
   fallback after partial mutation. Return ordinary driver continue.
   Do not touch Slot layout, refcounts, verifier/cache encoding,
   frame/global init or ownership. A broader path needs a separate
   proof; even the one-marker empty case must remain generic.

The structural prediction for an admitted N nested empty leaves:
same N original scope events, N allocator-backed beginUnwind
appends, N actual marker pops/releases and N endBlocks/report
calls and unwind pops. Instead of two full suffix-count scans
in the fresh generic path (26039/26082), use one backwards search
ending at the second marker (at most suffix length); skip generic
Unwind value working copies and irrelevant resource/defer/error
case dispatch. Initial admission is intentionally conservative and
may cost more than it removes. Count actual eligible/fallback
events, suffix visits, and canonical operations in a separate
diagnostic-only arm; do not infer cycles from this source count.
This variant deliberately does NOT remove the unwind append,
writer call or scope entry, and therefore is independent of
future predecoded microblocks D2. Test D1 alone versus C first;
combine D1+D2 only after both independently qualify. Avoid
introducing a generic optimizer framework or duplicating a
second evaluator.

## Precisely scoped acceptance before any performance assessment

- Same archived product/input identities and workload sizes from
  artifact 18158917484, as recorded in the earlier design:
  byte-at SHA256 `6f28d2a0fa521b7da078dd7e6dfac66a5c7f9e6679b3f120e52e9132b4d2ef1e`;
  byte-iter `ac11409c73d93d1db9a2b6d66e68b709210f2ce7863630c010d0f531bfad0b2f`;
  range `b5edd2bd3e191bf064a0abd96bc767deb0add49e5da07fb36edaf5d52127eeda`;
  exact byte stdin `1bc885f9caaae4f08008064629910ba0c04e058d0e5d784e923cd8cc84dd9dde`.
  Retain all 45 archived script and 6 structural controls against
  exact C and pinned Rust b293, plus cold/unchanged prepared cache.
  Include earlier unchanged comprehension/concat and 6aa core cut
  closure from matched-diagnostic receipt, as secondary scope for
  eligibility only; never substitute fixtures for the three main ones.
- Construct paired machine snapshots with the same ordinary event
  and canonical distinct paths. Cases: exactly one marker, two,
  many; outer defer immediately before top scope; nested frame
  cleanup_bases; extra non-marker cleanup below top; one-marker
  frame with marker below base (decline); actual top labels/hosts,
  value/return/transfer/failure scope, top action/errdefer, context,
  resource, stream, return/cut/active unwind. Require exact final
  PC, stack bytes by semantic tag/value, initialized flags, cleanup
  contents/depth, unwind contents, recovery, labels, failure and
  refcounts. Explicitly check one-marker path still performs two
  empty report calls and nested path one, with exact order across
  marker pop. Unit instrumentation observes actual helper calls,
  not an imagined underlying writer callback for empty bytes.
- Allocation-failure sweep on original entry and beginUnwind
  append (capacity boundary; same failure point, already-advanced
  PC, marker retained, identical live allocator state). Map all
  exact canonical fallible operations; if the pinned Writer can
  fail on empty write, compare actual failure after marker pop
  while unwind retained; if not, document actual writer semantics
  and use a test-only error-injection seam at endBlocks in both
  arms, not a claim of externally reproducible empty-write fault.
  Reject partial admission and preserve existing error ordering.
- Deterministic stop at every original boundary around scope
  enter, body stores, leave and increment/backedge; also just
  before/after append, after marker pop, before next PC. These
  latter controls must NOT invent a new signal poll in cleanup.
  Compare exact canonical PC, signal/hook/cancel ordering, exit,
  outputs, outer defer and cleanup state. Test preexisting primary,
  escalation-only internal state, second TERM, ordinary hook,
  worker, deadline/virtual clock, return/context/retry. Preserve
  all actual external TERM/deadline gates and the BPOZ342 hold;
  neither this optimization nor a correct diagnostic waives the
  incorrect successful termination.
- In observer modes (raw trace and coverage, worker/foreign), no
  optimized scopes are admitted; preserve actual event order,
  original span and coverage counts, and unchanged profile IR.
  Reconcile candidate counts against the canonical N appends,
  N pops, N report calls; prove non-observed eligible paths
  actually occur, not synthetic fabricated counters. If eligibility
  is rare, choose no D1 implementation rather than expand guards
  just for a benchmark. No new timing until quiet matched-product
  A/A admission is independently available and approved.

No code, workflow activation, timing rerun, pin, or production release
change. This is a source-derived split of the hypothesis; it is not
qualification of an implementation.
