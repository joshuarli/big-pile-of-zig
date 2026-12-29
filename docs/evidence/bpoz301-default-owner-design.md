# Default arguments: one real callee, one presence-aware prologue

Disposition: design held, not a source or shipping fix. This follows the
qualified fused ordinary Result-body change at 1e694ec3ed9a8a301e9754e13cf4224e31eaf7ec
and its independently admitted unit receipt bb13d6f151f251ccffd0bb57065491a5006c577e.
No default-owner code, protected outcome, pin, or live integration PR changed.

## Why this is semantic, not a missing diagnostic line

The actual final600 failure in upstream
tests/xsh/in-place-error-parity.xsh::test_method_failure_in_enclosing_expressions
has the right list-get origin but no logical read() frame. Neighboring body
cases pass. The prior body receipt records actual pinned Rust and final600
outcomes; the adjacent new reference receipt adds 37 actual Rust b293 controls
(no new Zig candidate run).

Observed defaults must return an ordinary or nominal Err as data; a later
question mark starts a new history. Eager propagation must retain the real
callee, origin and nested call order. DefaultReturn (lower.zig:448) carries
the owner and call span; lowerArgumentDefault:2639 inlines the default into
the caller. propagateResult:7849 can create a returned Result, but fused
list-get and parse bypass it. The evaluator frame is not the logical callee.
Even special ResultCallChain conversion is insufficient: observesResult:5125
forces observation inside active defaults; eval.passesUp (22359+) crosses
actual frames and plain barriers, and implicit failures can escape before the
inline branch sees a Result. Nested defaults, try, defer, cancellation and
contextual cleanup need the actual boundary. Never guess or append a frame.

The 37 new oracle controls establish:

- Static, pure, indirect callable, imported and named omissions use real
  source identities and invocation spans. After a successful default,
  body failure has one logical frame, never a declaration-span wrapper pair.
- Written arguments evaluate first in source order; a supplied side effect
  precedes omitted failure. A supplied invalid Int-to-UInt guard rejects at
  the true caller before an omitted initializer. Explicit null is present.
  Defaults evaluate in parameter order, stop at first failure, and are
  bypassed when supplied. Prior parameters are not visible to defaults.
- A default-local context labels an observed error; surrounding caller
  context is attached only when propagated through it. Default defer and
  errdefer execute before body/observation. Early return skips the body;
  a default-local try can recover and supply a value.
- Typed Trouble.Bad retains its typed payload; later propagation resets
  origin; Trouble-to-Other is a checker refusal. A plain default remains
  fatal even inside an observing Result caller.
- Invalid prepared UInt default names the caller; supplying valid UInt
  bypasses it. Forward-name refusals are preserved.

## Reuse the verified stream default entrypoint

An omission-mask wrapper that tail-transfers into a body is better than
synthetic stack frames, but neither body duplication nor tail relocation
is needed. Exact lowerStreamDefaults (lower.zig:1170) is already a
presence-aware, callee-owned entry prologue. Its stream_default branch
evaluates an omitted initializer into the typed parameter slot and then
falls through to the *same* body. The cursor retains original argument
slots; ir.none means missing argument, not explicitly supplied Slot.none.

The existing verifier models this precisely:

- stream_open permits missing operands only for declared runtime defaults
  (verify.zig:1939+).
- stream_default checks the parameter and branch targets (1947+).
- initialized (3322+) initially marks only non-default parameters;
  the supplied edge (3351+) marks the actual supplied slot, while the
  omitted edge must write it before joining. Preserve that definite-
  assignment contract.
- streamBodyStart and successors already understand this prologue.
  Preserve cursor presence, stream construction/pull laziness, height
  and cycle gates.

Generalize the same metadata/op to real ordinary pure/proc functions. One
callee frame executes the prologue and body; no body duplication, frame
reallocation, new user-facing call ABI, or synthetic invocation.

## Prescriptive integration sequence

1. IR/verifier first. Generalize Function.stream_defaults to parameter
   default metadata for pure/proc/stream, distinguishing declared defaults
   from runtime initializers when prepared constants are supplied before
   entry. Generalize the existing branch op. Ordinary call operands may
   use ir.none only for parameters with a verified runtime initializer;
   definite-assignment skips only these absent reads. Require the verified
   prologue shape, one parameter initializer per declared runtime default,
   no body branches back into it. Reject uninitialized omitted reads,
   required omissions, invalid operand types and malformed metadata;
   exclude entry/test/worker/synthetic-only frames. The executable digest
   binds prepared-cache data; update any changed schema and retain
   malformed-cache verifier controls.

2. Real static prologue. In lowerFunc after begin(instance.locals), lower
   the default expressions against their own declaration/instance slots,
   then normal body; preserve initial frame scope setup, including stream
   ownership. In callFuncTarget/argumentsWithMode, evaluate written
   arguments exactly once in source order, snapshot/layout existing
   check.ArgSource plan, validate supplied args and prepared call-site
   UInt guards before invocation, then use ir.none for runtime omissions
   (including named holes). Do not lower omitted default ASTs in callers.
   Return/try/Result propagation now leave the actual invocation.
   The previous fused list-get mode becomes 1 for a true callee-owned
   ordinary default (never for legacy inlined defaults). Update the
   old physical-owner test to assert placement in the callee and absence
   in caller, retaining all invalid-mode/owner controls. New direct
   source proof can be independently admitted against the static subset
   of reference cases while dynamic paths and current stream behavior stay
   unchanged; explicitly retain their holds and do not call this campaign
   closure or remove legacy routes until steps 3–4 are proven.

3. Presence and callable transport. Static ordinary frames retain the
   authenticated ir.extra operand list or a compact explicit presence
   value; runtime trailing callable arity can derive prefix count, and
   dynamic module named calls use validated presence mask (existing max
   arity 8), never inspect Slot.none. Reuse existing typed signature/arity
   guards and actual return/observer/cache flags. Fully supplied calls
   should not allocate a mask, and no-default functions should have no
   new dispatch cost. Any all-supplied body-start fast path must not
   bypass required frame-scope setup, procedure trace or coverage.

   Existing lowerCallEntrypoints:942+ makes trailing arity wrappers and
   a second call at decl.name_span. call_entrypoints Range is also erased
   handle admission (verify:185/1563/1586/1619), command_program traversal
   and remapping, callPureHandle and utils.cache. Reconcile these users
   together: derive supported trailing arity from canonical default
   metadata, enter the actual full callee using validated prefix presence,
   preserve user-visible signature/caching, update arity-mutation tests.
   Do not point arity entries at an incompatible full function under
   the old verifier. Retire redundant wrappers only after proof.

4. Foreign module path. callableExport:870+ and lowerDefault:898+
   currently make per-parameter plain thunks; advanceModuleCall
   (eval.zig:25748+) runs them before the actual export's frame, so the
   default cannot be observed as the export's Result. Materialize/check
   supplied slots/schema in declaration order after the caller's
   written evaluations, derive named presence separately, then open
   the actual child export with its existing for_try/observes_result/
   completes_unit flags already established. Preserve cross-machine
   data ownership, caller span identity and error transport (never
   put parent span indexes in the child's table). ModuleExport defaults,
   field defaults, schema and rest remain its public contract; retire
   parameter_thunks only after migrated module verifier, delegated
   recovery/cleanup/cache/copy tests pass. Static imports use the
   declaration's existing qualified name. Add actual dynamic module
   differential controls before claiming that path.

5. First-fault/lifetime integration and qualification. Current inline
   defaults run before required-body capture checking, with defaults-only
   global reads late. Preserve this ordering: fully supplied calls retain
   ordinary admission; omission calls defer body-only capture checks
   until body entry. The two new forward-global controls reject at Rust
   check time; no runtime capture proof is claimed. Requalify actual
   capture initialization and default-only failures. Preserve the
   existing recursive-default rejection: checker recursive_default_member
   and lowering's inline depth/cycle checks otherwise cease to prevent
   runtime recursion. Record checked omitted-call dependencies or retain
   exact cycle refusals; coordinate checker changes with its owner.
   Preserve frame/hook/worker/default cleanup lifetime, allocation
   failures, nested cancellation and deadlines. No duplicate trace
   invocation; default body-failure must report the real call only once.
   Verify default-local defer/error/early-return and typed/plain barriers,
   original in-place-error parity, prior fused body unit controls and
   all new reference scripts. Qualify stream behavior unchanged,
   supplied/no-default perf and code size before promotion.

## Explicit verifier/cache mutations for the implementation

- Missing required arg; invalid runtime default mask or metadata length;
  missing prepared guard; wrong supplied slot type; explicit optional
  Null must be supplied, not omitted.
- Default op in entry/test/worker or unrelated function; wrong
  parameter/type; duplicate/missing initializer; invalid target,
  omitted slot read before definite assignment, branch into prologue
  from body; malformed omitted operand count.
- Wrong erased trailing arity, unavailable target, invalid named mask,
  mismatch Result or typed error family, invalid module contract/default
  correspondence or cross-machine source/span.
- Existing fused-body invalid-mode/owner mutations, failure/cancellation/
  cleanup checks, allocation failures, malformed prepared-cache data and
  executable-digest mismatch; static and dynamic direct call behavior
  with no omitted arguments and existing stream laziness unchanged.

## Hold

The first real static/direct prologue tranche is implementable against
the verified stream model, but static, erased callable, command-program,
module delegation and verifier invariants are coupled. A partial
migration that skips guard timing, late captures or default cycles risks
new semantic defects. Do not merge it as default closure or weaken the
old tests to accept a convenience implementation. The source has not
been changed; the raw contracts above and existing qualified unit lane
are the exact resumption point. No hosted run, product build, native
default qualification or performance result is claimed.
