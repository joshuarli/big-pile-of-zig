# BPOZ-301 proof-only discriminators

These cases are not in the canonical paired selection, not a new baseline, and
not a claim about the candidate's behavior. Use `selection.tsv` with the
existing parity runner once its exact retained candidate and reference products
are available. Keep cache off. The ordinary frame setting must be **unset**;
only the forced-frames case explicitly sets `XSH_INTERNAL_TEST_FORCE_FRAMES=1`.
Setting it to 0 is not equivalent (published reference traps); that mistaken
invocation was discarded before the recorded oracle run.

## Revision and evidence

- observed candidate: BPOZ 5ede56077bb4ad90232b7aa54f4775842647c6e4
- target: XSH b29303014216eda9e3ec3625f37d1b89d9003c34
- observed (not promoted) candidate-second gap partition: BPOZ 740d9ffe5b2155c60d6aba624c43b7a739c43bc7, run 52219971823 / artifact 18022725654
- actual published reference used for these small oracles: xsh SHA-256 `4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f`, xsht SHA-256 `8083ce60ddf32bf51e7036a4b2a30a996f99e1eebede9d4e1d82bdfced582fa7`; both report exact target revision. These are not source-built native-proof products.

## Static-module match

Five original target tests differ in the observed receipt:
`test_module_match_controls`, `test_module_match_leading_exit_completes_after_later_arms`,
`test_module_match_leading_exit_in_inferred_signatures`,
`test_module_match_leading_exit_in_loops_and_stages`, and
`test_module_match_nested_leading_exit_completes` in
`tests/xsh/module-match-fallthrough.xsh` (target blob 2d90bbe786c13f90a5e726ab0dec415a0a42a638).
No nested candidate diagnostic was retained. Do not infer a common cause from these IDs.

The 23 reference discriminators distinguish loading an unused module, a closed
pure enum match, explicit versus inferred Unit Result, match bound to a local,
nested match, loop return/break, generic parameter, direct Result versus
`Result[Any, Error]` wrapper, local versus imported enum, legitimate module-qualified
variant patterns, forced frames, and two separate negative controls.
All 19 intended successes completed with status 0. Four negative cases returned
2 with the expected error(s): an Int function with a Unit fallthrough and
invalid same-module type-qualified enum patterns. Their stdout/stderr digests
are in `published-b293-oracle.tsv` (check summary times omitted). The success
output variants are `missing\nx\n`, `error m\nx\nok\n`, and
`ok\nx\nleft\nok\n`.

Source audit: the checker's exported-proc `hasInferredProcCompletion` is
syntactically selective; declaration return inference also uses `containsFail`
and `armsContain`. `scalarMatchType` distinguishes recognized nullary enum
variants from a binding using checked enum coverage. A failure even in an
explicit, closed module could instead be preparation/lowering/export; a failure
only for the reporter wrapper could be Result erasure. Inspect the first exact
diagnostic and favor the earliest boundary. Do not alter return inference based
only on the observed aggregate failure IDs.

## Worker temp resources (high fanout, independent)

The exact target source `core/tests/test-diff.xsh` and
`core/tests/test-cmp.xsh` each have a recorded-case `par-map(jobs: 8)`
whose direct `check(ctx,...)` → `invoke(ctx,...)` call graph invokes
`test.temp_dir(ctx,name:label)?`. All 38 diff and 8 cmp IDs are unsupported
in candidate-second. This is an observed 46-ID population, **not** a promise
that one fix admits all 46.

Candidate 5ede5607 has a definite source-level admission barrier:
`apps/zxsh/src/lower.zig` emits `.test_temp` and checks the worker direct-call
graph with `workerRefusal` (line 195); `verify.zig:refusalFrom` explicitly denies
`.test_temp` (line 242). `eval.zig` already shares the parent atomic temp-path
counter with worker machines (line 5649), and `testTemp` (line 31277) operates
under TestContext's temp_root with the worker's allocator. This proves a barrier
if the checker reaches it, not that it was the first actual refusal.

Exact published-reference worker test `worker-temp/worker-temp.xsh`
(SHA-256 b917be092e262e87e9f0491178ae94dae5dda4eac52aaed18ba6f60685733748)
was staged as tests/worker-temp.xsh and run by `xsht test -j 1 tests/worker-temp.xsh`
in an isolated TMPDIR. All four tests passed: jobs 1 and 2 for temp dirs
with per-item marker writes and temp files with unique same-name allocations
and exact per-item contents. No external child process was needed. An initial
invocation from outside tests/ discovered no tests; the corrected run passed
4/4, with 0 failures/skips. This is not candidate admission, process ownership,
cancellation, or allocation-failure evidence. The next exact candidate replay
should isolate that first refusal, then verify resource uniqueness, own-child
independence, cancellation cleanup and allocation failures before any verifier
admission change.

## Other observed gaps to triage after exact replay

- `list-pattern.xsh` (11 unsupported) and `pattern-aliases.xsh` (12 unsupported)
  in the original candidate should be replayed on the staged BPOZ-288 semantic
  batch first; don't duplicate that work.
- `run.xsh::test_status_of_a_program_that_cannot_start_is_exec_data` differs;
  replay recovered #212 status repairs before adding a new patch.
- Two direct `uint-mutation.xsh` owned-record-list append differences exercise
  RHS evaluation before reading the current field, self alias/snapshot behavior,
  and rejection after RHS mutation. These are valuable next deterministic
  discriminators, but source inspection alone does not establish the cause.
- Six signal-materialized-map differences all require measured overlap with a
  long replacement. Retain actual trace/timing evidence; no speculative change.
