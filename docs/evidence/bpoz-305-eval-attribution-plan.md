# BPOZ-305: isolated evaluator attribution candidate

The exact diagnostic pair and 102 raw matched observations are archived at
`dot/bpoz-305-matched-diagnostic`, commit
`d3ec47e33eef32675af1d3ba74b2ad95e52365aa`. All six workloads were slower
in the revision-bound ZXSH product with effect above same-product noise;
the evaluator accounted for 99.3–99.9% of measured CPU. This does not prove
the cost of any individual handler. In particular the singleton list
constructor already reuses an unshared one-slot list; an allocation per item
cannot be inferred from the lowering.

This independent diagnostic-only branch starts at exact tested source
`a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35`, not the shared semantic
integration branch. `-Deval-counters=true` enables the counter module;
`ZXSH_EVAL_COUNTS_FILE=/private/fresh.json` selects a fresh, exclusive Linux
output file. Default builds compile out all counter operations, TLS state
and output. The profile records only the thread that begins the entry
preparation; spawned worker threads are excluded. Counters saturate at
u64 maximum; use the serial workloads for interpretation. No timing or
heap allocation occurs in the observed paths. Snapshot creation is
best-effort, after execution, with a bounded fixed buffer, and changes
neither program output nor exit status. A diagnostic controller must
reject an absent or incomplete receipt.

Measurements distinguish:

- Actual dispatched opcodes, after existing pre-dispatch stops/deadline
  checks, from stop-point queries and pending signals.
- Singleton-list reuse from attempted and successful fresh construction.
- Common newList objects and initial capacities, not every list allocation
  throughout the evaluator or general allocator traffic.
- Extend calls, item demand, copy-on-write attempts/successes, and actual
  capacity increases, not inferred allocator calls.
- Common store-old/share/release invocations and nonref, borrowed text,
  owned text and other tag classes, not a count of every refcount mutation.
- Existing worker, deadline, coverage and trace paths without reordering
  checkpoint, deadline, trace, fuel, or evaluation behavior.

The new unit fixtures check event/slot/opcode recording, JSON fields and
saturation. They are source-only until a pinned Zig native test is
executed; no profiler build, count result or speedup is claimed yet.

Before making any optimization decision: build same exact candidate tree
with counters off and on using the existing pinned static-musl ReleaseSafe
product graph; compare off-build bytes/codegen against the exact unmodified
source with identical revision/profile metadata. Run each of the six exact
inputs with fresh profile files, confirm stdout/stderr/status equivalence,
check `dispatch == sum(opcodes)`, `list_new == singleton_list_reuse +
list_new_fresh_attempt` in successful runs, initial capacity/requests and
attempt/success bounds, and zero trace/coverage/signal-path activity on an
ordinary run. Repeat exact input counts, compare scaling at two sizes,
and reject a missing or saturated record. Run interruption/defers,
deadline and tracing/coverage controls with and without observation.
Do not use instrumented execution times as performance results. Only
after material source attribution, propose the smallest semantics-preserving
intervention, independently qualify, then rerun the uninstrumented matched
diagnostic and full campaign gates.
