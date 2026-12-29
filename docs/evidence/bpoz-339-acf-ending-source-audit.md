# BPOZ-339: acf ending timing source audit (hold)

No source change, rerun, changing the modeled expectation, or release approval.
Exact candidate acf287828320630b8c121a94069d80538362580b (tree
ca0fd33bce7c82e5914357bf9a029991d834e684), baseline
f95f0d4047e7d72aabe1813d836346b7701e498c, Rust reference
b29303014216eda9e3ec3625f37d1b89d9003c34.

Independent ZIP verification of [run 52564388685](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52564388685),
artifact 18164526444 (12,312 bytes SHA256
b0c312b8ca4f7146460480a230abda7e4159847f77b99d99ac489c24a2f4477e):
16 unique members, all CRC-valid, 108 rows. Unchanged original source
SHA256 ac0e8f4b009e1cbab8c1738479cace69a7ba1b924bb59ecbb8ffefc398f35b37,
24 each arm. acf ordinals 18/19 both exit 0, exact stdout
`s2\nge\ng\n`, empty stderr, launch-to-observed-exit 357.337361 and
360.946309 ms; f95 and Rust both 24/24 expected, acf 22/24. All 12
instrumented per arm expected; six acf accepted-before-earliest-deadline
samples, six incomplete, no wrong success. No handler timestamp for either
failed original. The reported process elapsed time is not the actual
within deadline or signal delivery time. No inference that absent marker
means late/no TERM.

## Exact code comparison

Read both full evaluator blobs, f95 22db2168450b118ac38a13b0fc209689aad1bfd4
and acf daf6e69d75c4c4690d8ce0b11e2f9e0343914ba8. The exact method
bodies of Relay.relay/checkpoint/expire, expireRun/expireCommand,
checkWithin, answerSignals, stopPoint/stopBody, driveLocal, beginUnwind,
beginOwnCleanup, endCommandWait, sleepDuration and unwindWithin are
unchanged. runProcess adds only optional authenticated child coverage
environment export (not admitted in this witness); runInstructions changes
coverage dispatch, dynamic module access and block-device stream dispatch,
not the ordinary run branch. The new unrelated status identity and shared
test temp paths cannot themselves establish causal cancellation changes.
Compiler/IR impact is independently owned by the release lane.

Process root blob 8430ecba4286842b06ea085f130ea8daf3040529 and status
blob 39ed34ac343e0445ac8e240a501a16fcd2492552 are **identical** across
f95/acf. Child.waitChecking (root.zig:445–454) runs its relay checkpoint
before waitWoken, then returns null if the deadline is expired after wake.
Status.waitWoken (status.zig:211–244) returns null for either deadline or
readable wake descriptor; that same return does not convey which event
was first. Thus a handler delivered predeadline but checkpoint delayed
past deadline can converge to the same timeout path as a truly late TERM.
This is a source-level possibility, not proof of a lost signal, and
changing general precedence in either direction risks other endings.

## Concrete conditional path to observed wire result

On candidate, `within_begin` (eval.zig:28877) installs actual scope
deadline; runProcess (34000) chooses scope as earliest and captures that
deadline (34125 onward). After no term from waitChecking (34222),
`scope_first` takes expireRun (34236, 34371), whether relay.signal has
already been set or not. expireCommand (34383) returns WithinExpired
outside a deferred-action try. driveLocal (26410–18) unwinds within,
pops the deadline when leaving that scope (25983–85), makes the timeout
a typed failure value, and sets PC to scope.end (26293–26318). The next
top-level checkpoint may see pending TERM: stopPoint (27380) classifies
it as .statement if betweenStatements (27433). answerSignals (27325)
sets shutdown_exit=3 via failForShutdown; stopBody (27483) at .statement
returns .halt with value 0, not an exit event. beginUnwind (23259) and
beginOwnCleanup (23290) keep the error-cleanup flag because shutdown_exit
exists. Root errdefer prints ge; root defer prints g then exit 0.
The final .halt selection (26376) is `met orelse shutdown_exit ...`:
the defer's status0 wins, whereas .exit mode would pick the body's exit
status. The result is exactly s2/ge/g/status0, without reaching either
"never", and without requiring a signal to be lost. This path remains
a hypothesis until actual failed-row event observations establish it.

## Pinned Rust reference semantics

Read actual b293 source, not current master.
eval.rs blob 656ac607961aec6b08ca12ac05eee2fc03505fe3:
service_pending_signal checks within deadline before snapshot (5757,5767);
with no hook/active managed work, 5832–34 sets shutdown status/complete
and returns Ok. Within timeout is an ordinary ResultErr at the boundary
(explicit_run.rs 49ad60a88de0f6b33cd117e90b0736d8a242270a:16237–52;
eval.rs:5678–98). Root Let consumes Continue, defines the value, and
continues (driver.rs a0cb9faa3f31c7e8b009a754529c46b4ff2583d1:304–364).
Root eval loop checks service_pending_signal before/after statements
(eval.rs:7194–7212,7344–62), breaks normally on shutdown_complete; root
script_failed includes shutdown_status (7537–39), so ge runs. With no
prior abort/traceback, cleanup's exit0 becomes the selected abort
(7626–28); later shutdown status only overrides when abort.is_none
(7645–50). Therefore TERM first *serviced at root boundary* after the
timed-out expression can legitimately return0 in the oracle too. An
earlier TERM at an expression-level interruption checkpoint may yield
abort3 (explicit_run.rs:6119–25 calls service_pending_signal then
shutdown_abort). Do not equate time of kernel kill acceptance, handler
delivery, runtime observation, and statement boundary. The conditional
source path is not an observed Rust0 or permission to accept acf0.

## Required discriminating observations (release lane owns probe)

Use preallocated bounded atomic records; no logging/allocation or new
unsafe work inside signal handler. shutdown.record (731–742) already
takes monotonic nowNs (632–36); capture that timestamp on successful
first CAS. The existing primary_at intentionally stores zero without
active parallel stages, so it cannot establish timing in this witness.
Record actual within_begin deadline (same/validated clock domain), sleep
return, spawn before/after, waitChecking entrance/return with absolute
deadline and relay.signal; Relay.relay first assignment (805,829).
If possible distinguish waitWoken deadline/readable-wake return separately,
without changing any wait behavior. Record expireRun/expireCommand,
WithinExpired unwind or cancellation failure, actual deadline pop and
timeout Err+scope-end PC, stopPoint classification and Step, answerSignals
state, root unwind mode and final chosen status (met/shutdown_exit/outcome).
Preserve original fixture/source/hashes; record failure ordering, overflow
refusal, and trace perturbation controls. A correct-only instrumented
sample is insufficient. A primary recorded before its actual deadline
but observed only after wait timeout calls for comparing against the
same Rust interruption checkpoints, not a global "signal always wins"
fix. A genuinely late TERM observed at root boundary with matching Rust
semantics indicates timing-sensitive model/fixture admission, not proof
of regression in event handling.

**HOLD**: candidate source and modeled outcome unchanged; observed two
original wrong statuses retained. Need actual failed-row timing and
control-flow records before choosing any fix or release action.
