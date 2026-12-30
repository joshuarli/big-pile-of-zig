# BPOZ-291: exact unselected-source denominator, selected execution proof

**Research/acceptance contract only; no candidate source implementation or
qualification.** The original nested scratch coverage test remains held.
The independent capture-root mapper correction does not repair this
coverage refusal, and neither should this document reduce admission.

## Actual failure and reference evidence

On exact candidate 781550737e2086ba01a4cb55d1d56ea2b270770e/tree
9407ff3a9ba23264cbc8702cc48478790bf074f7, run 52679531269, the
unchanged `tests/xsh/tooling-test.xsh::test_runner_cov_exact_prints_coverage_sections`
failed with child status 2 and
`coverage requires a verified static source-site plan without unmeasured branches, dynamic modules, or child scripts`.
The original sibling `test_runner_cov_list_does_not_execute_tests` passed.
Rust passed both originals. Raw artifact 18213155736, SHA-256
bc437b5bb6759b2e5256385e65fca7ab7fd562a4214d2ce16150f91cbd4a90d6,
durable ac6bd914d316e6e9c6d82cedc23db3be312d51b0. Candidate direct exact
coverage also refused status 2. This is real product behavior, distinct
from the separate parity capture mapper error.

A source-preserving reference-only local observation used the authenticated
b29303014216eda9e3ec3625f37d1b89d9003c34 verification trio from existing
artifact 17962940897 (ZIP SHA-256
5ef7711bdd2defc8432443b31e52dde3505d8524bd6763ed753c272448b0c5d5):
xsh f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc,
xsht 31195b588f95abbe7d0a9678a82fcfe165e9e5ca032b5eac3f4054b7f39a0b6c,
helper dae281e5b2e8028673de55191186ac8995d98ffb05a71364546f5fe786bc24c1.
Only the two original untouched files from the shared raw scratch arm were
copied to a fresh ordinary project:
`tests/xsh/basic.xsh` blob 72b28f3cb6b1816b36d83bf02843ef17d7237e34,
`tests/xsh/tooling-test.xsh` blob 43a77977a930a5a3e3eca3c953a547d2acfbf1d8.
Private HOME/TMPDIR outside the project, sanitized environment, native
Linux AMD64 uid/gid1000, one invocation:

```sh
xsht test --cov --cov-json "$RECEIPT/coverage.json" --exact tests/xsh/basic.xsh::test_pass --events-jsonl "$RECEIPT/events.jsonl"
```

The actual reference selected/started/finished sole ID, passed, status 0,
complete collection, no skips. No candidate runtime, host/device/network
test, rebuild, or new workflow. Actual JSON and events retained under docs/evidence/raw beside
this contract; SHA-256 JSON
c7e2401945e81224c96ed142d3ec85470fc1028ea962884abc191571ceb8c949,
events 85f6dd8e9a4d2de6929819e96d0e3904d6b3ca615c4e90e489fc521e188ce93b.
Actual text stdout SHA-256
0021676522287361961cf7645afcbe75bd20c425f728513be805c443ea607ed6,
empty stderr and exit0. The observed text matches the prior graph's
reference denominator exactly.

| Source | AST executable / observed lines | Proc entries / observed | Branch points / arms / observed arms |
|---|---:|---:|---:|
| tests/xsh/basic.xsh | 210 / 1 (line 2 only) | 24 / 1 | 35 / 74 / 0 |
| tests/xsh/tooling-test.xsh | 268 / 0 | 22 / 0 | 54 / 108 / 0 |
| Total | 478 / 1 | 46 / 1 | 89 / 182 / 0 |

Scope is 2 source files, 1 observed; no unavailable sources, no
line-basis fallback and no fused branches. Reference JSON has
`unobserved_children_possible: true`; do not claim unknown/ordinary
children observed. Basic branch inventory: loop5/10 arms, try19/38, if7/18,
bool4/8. Tooling: try49/98, loop3/6, bool2/4. The exact executable-number
arrays, branch start/end offsets, line, kind and arm names/counts are in
the raw JSON (not merely totals). The canonical compact JSON line-array
SHA-256 values are basic
f5b69ea6b06be54824e9f8cef90f9c7e9d95b1922b9fa3187e2142f32ff91b8f,
tooling 8fe8337fa3ffada8e93c321a34c6290e87da3fb533162f6adcb49e88133948cd.

## Distinguish denominator from admissible observation

Pinned Rust source `crates/xsht/src/cli/coverage.rs` blob
7e8c57d4bc82f8fced13c648d85901f80feacc29: `parse_source_metadata`
constructs the branch inventory from non-synthetic statement/expression
rows and `collect_statement`/ `collect_block` construct independent
AST line/procedure denominators for all source files. The parser, not a
line or declaration regexp, determines what is a statement. Condition
and iterable spans, guards, nested blocks, and entire written source
spans matter. For example tooling has apparent declaration lines inside
literal test-script strings; counting those would inflate the denominator.

Exact candidate `Coverage.zig` blob
6589853edfdcff999b240e6153706667b60de1f2 mixes denominator registration
with current narrow executable admissibility: `register` visits every
discovered function, requires simple expressions/single-line supported
sites and refuses other statement forms. The unselected second basic
test has a list-valued binding and for/guard loop; the third has
`test.run_script`; numerous tooling tests are unselected complex cases.
Either such form can independently refuse the entire discovered source.
`Coverage.bind` then rejects any other-image opcode in the whole IR,
even an unselected test. The generic actual diagnostic does not identify
the first return site; these are source-demonstrated independent blockers,
not proof of a particular first reject. The scratch change's
`register` loop preimage is unchanged except reporting bookkeeping.
A simple private discovery/path correction cannot solve these semantics.
Do not bypass the guard or omit unselected code to get this test green.

## Proposed strict, bounded source slice (review required)

1. Extract complete **source metadata** from authored AST, independently of
   execution: exact source identity, executable line set, proc declarations
   and branch inventory (span/kind/arms for loops, try, if, bool among
   fixture shapes). Follow the pinned Rust visitor and parser span
   semantics; retain unselected/discovered files and zero-hit branch
   metadata. Refuse unsupported metadata or parse identity; never label
   a successfully parsed source as line fallback, ignore unsupported
   unselected blocks or count text by regexp. Freeze the exact two-file
   metadata oracle above, plus small independent fixtures for span/branch
   forms and invalid/embedded/excluded source boundaries.
2. Keep **executable admission** independently fail-closed. Exact actual
   runner selects function index and ID (`main_xsht.zig` d1d86920);
   evaluator `executeTest` (`eval.zig` bb0c5be7) first runs function0
   initialization then selected test function. The initial new text-only
   tranche should admit only a *verified closed leaf* selected root and
   entry0, with all actual reachable opcodes from an explicit proven set
   and no unresolved/dynamic/module/other-image/worker/stream/default
   calls or unmeasured branch. The existing admitted counted/branch/child
   routes remain strictly validated as before; do not silently broaden
   those paths through the new slice. The actual selected
   `test_pass` source is one literal assertion with no params, and its
   file has only declarations; the expected closure is entry0 + selected
   test function. A source-bound product/unit preparation must verify
   that actual IR and code ranges, not infer it from this source shape.
   If whole-file coverage preparation cannot produce verified IR, hold
   rather than strip unsupported source or repin. A later static
   interprocedural closure needs explicit verified call target/entrypoint
   resolution, not guessed name-based reachability.
3. Reuse existing recorder identity/fingerprint for full source and
   program, guarded code length and actual observed bitmap/branch counters.
   Bind execution sites to the independently registered metadata only
   when their function is in the actual admitted closure. In this first
   new route restrict to one exact selected test (or demonstrably
   per-test masks), never credit another selected test's closure.
   Retain full raw counter order/fingerprint across worker transport;
   require no bit or nonzero branch counter outside the admitted site
   mask. Missing, foreign, duplicate, inconsistent or unmeasured actual
   events remain incomplete/refused. Static metadata is the denominator
   only; it cannot provide observed hits. Preserve all prior JSON wire
   guards and exact branch/child qualification; do not claim newly
   supported general JSON/branch observation solely from zero unselected
   counters or text success.
4. Acceptance is an actual candidate static native product with pinned
   b293, unchanged original two fixtures/test IDs, exact scope and status.
   Match all per-file AST line sets, proc counts and branch inventory
   against frozen reference JSON in a source-bound metadata test; text
   report must yield 2/1 files, 478/1 lines, 46/1 procs, only line2
   credited, complete trace. The original nested text coverage and
   listing must actually both pass. Keep candidate JSON for broader forms
   held until exact structured metadata and observable branch sites are
   qualified independently. Re-run existing admitted counted/branch,
   exclusion and failure/non-admission controls and strict source
   fingerprint checks. No raw output/status/timeout or fixture edits.
5. Mandatory negatives: selected other-image/test-script, dynamic
   module/callable, unknown direct/default/worker/stream route,
   unmeasured selected branch, unsafe entry initializer, and
   malformed/foreign source/site identity refuse before execution where
   statically knowable. A forged observed nonzero outside closure must
   never publish a complete receipt. Unselected complex code must remain
   in exact denominator, unselected syntax/metadata failure must be
   visible and source edits must change fingerprint. Preserve known
   coverage child, JSON/type/import and branch limitations; no generic
   unobservable child promotion.

Only after independent AST/IR contract review should this source work be
implemented. No new product implementation, qualification, pin/ratchet
mutation, release decision or test rerun is made by this document.
