# BPOZ-291 counted-child focus gate

Status: inert qualification plan. It does not authorize a runner, create a
workflow, or claim an integrated pass. Use the one eventual exact integrated
graph, not a second independent product build. Hold promotion separately.

## Source and allocation audit

- Coverage selection is read only by direct `runScript` when the actual trace
  directory is present. The counted reader must opt in by exact directory
  equality. An ordinary process, even if only the counted marker is inherited,
  does not opt in. The branch-free parent child path still consumes the old
  source plan, strict decoder, and exact source-digest checks. No loader,
  prepared-cache, verification, IR schema, v1 fingerprint, or cache version
  was modified.
- The rich sidecar owns no evaluator values; source spans are checked against
  the written AST and actual verified program. An exact second child-only
  lowering statement sidecar corroborates the shared v1 record's PC and full
  authored observed span, not only its start offset. Duplicate/missing PCs,
  mismatched op/decision, lost procedure entry sites and their physical function
  PCs, foreign code slice, unsupported modes, and unmatched collect/par-map
  regions fail closed. Actual call and definition locations remain distinct.
- Planning uses the existing preparation arena and propagates allocation
  failure before script execution. The new dedicated event arena has a
  thread-safe backing allocator and is touched by collection only under the
  existing trace mutex. It is not the caller/VM arena. Worker joins complete
  before rendering. The trace writer defers cleanup before the arena while
  the plan remains valid in the original caller arena through the run.
- Event-list/map/key exhaustion invalidates the entire receipt. A render
  allocation error leaves no trace file. Only a completed bounded buffer is
  handed to the existing exclusive writer; a file write error removes its
  partial file. A failed script status is not converted into receipt success
  or replaced by a receipt I/O error. Nonzero rich results publish no receipt,
  because the real live worker can bypass job.end when runItem fails, and
  unwind does not independently guarantee every stage exit. A live worker
  returning an error also invalidates rich accumulation in case the outer
  route handles it. Ordinary events and replay selection
  are unchanged; rich workers stay live, including quiet Bytes callsites,
  so legacy order is not reconstructed from worker timestamps after joining.
- The new no-op dispatches exist only for actual written loop-entry and
  list collect boundaries in this opt-in build. They are not emitted by
  ordinary or strict parent lowering. Loop/try zero counters reflect actual
  branch decisions; synthetic worker proc entries are absent, and checked
  jobs are recorded only after the VM has accepted the bound value.

## Focused shared graph

1. Pin exact integration revision, tree, workflow driver, Zig 0.17.1 bundle
   SHA, build flags, independently held b293 Linux runner digests and the four
   original fixture blobs. Borrow already-built exact static-musl AMD64
   `zxsh`, `zxsht`, helper and app-units from the shared integrated build.
   Record binary hashes and ELF machine/INTERP/NEEDED checks. No emulation,
   fixture replay substituted for a native invocation, or fallback runtime.
2. Execute the exact unchanged native ID
   `tests/xsh/coverage-decisions.xsh::test_nested_coverage_counted_wire_requires_reader_opt_in`
   on both exact products, retaining both raw summaries and actual process
   invocation records. Require exactly one pass and no skip on each.
3. Run the frozen 260-byte child directly for legacy/unset, stale/mismatching,
   and counted/same directory in clean independent directories. Before each
   run record fixture file identity. Require status 0, exactly one bounded
   receipt and write only in the declared directory. Match pinned Rust and
   stored oracles after canonicalizing only the exact file path and replacing
   an optional source digest with its independently verified source identity.
   Require equal multisets of row shape, span, identity and multiplicity:
   42 legacy and 42 stale rows; 28 counted rows. Require real module call and
   result pairs (legacy/stale seven each; counted 4+3), exact loop true4/false1,
   try continue4+3 and paired zero exits, actual proc definition and call
   locations, one checked binding outcome, and three matched job lifecycles.
   In parallel legacy traces require global lifecycle and per-call causal
   ordering; do not depend on incidental total ordering of separate workers.
4. Use the compiled exact source observer negative unit (foreign code identity
   and length, unused valid statement PC substitution, changed statement end
   with same start, out-of-range decision PC, changed authored decision range, invalid function
   definition and foreign stage span); require the original valid plan again
   after restoring. Use the exact allocation-exhaustion unit in ordinary
   event capture and render paths; require no complete payload after either
   failure. Retain raw one-test source-unit records rather than summary-only
   success.
5. Run the strict v1 leaf unit rejecting new optional fields even when JSON
   `null`, and replay the original exact legacy bytes. Repeat the earlier strict parent ordinary-child ID and an unchanged
   ordinary raw trace/cache route. Negative direct controls: only counted
   marker (no receipt); missing/empty directory marker atom (refusal); a
   statically well-typed unsupported if/else or import script writes no
   semantic stdout or wire when trace opted in. Do not manufacture trace
   JSON as test harness evidence. Report any failed exact branch and preserve
   all raw receipts before considering another run.
6. Run the selected exact unit `failed rich child keeps its status and
   publishes no receipt`. Also derive two direct runtime-negative scripts
   from the unchanged 260-byte oracle: (a) replace only the final list
   assertion's `[2, 2, 2]` with `[3, 2, 2]`; (b) change only the worker
   callback's Bytes unpack width from 1 to 2 (leave the loop intact).
   Require same real nonzero status under clean non-coverage Rust and ZXSH,
   then the same candidate status with rich opt-in, and no receipt file or
   new receipt directory. Preserve actual stderr and exact derived hashes;
   no claims of Rust failure-receipt parity. Strict parent v1 failure output
   remains independently governed by its prior path.

This plan does not change pins, held release conditions, or package behavior.
