# Rebase the diagnostic on the final integrated reference source

The old pinned a0989 product pair measured a genuine evaluator-dominated
slowdown; the counter source and leaf evidence are durable. However
BPOZ-17/#218 changes actual runtime dependencies and the final ZXSH
reference source is still converging. Retain the old a0989 one-job
workflow inert; do not run three heavy builds on a stale baseline.

## Exact source overlay

1. Wait for coordinator's immutable final reference candidate SHA and
   actual accepted native product receipts for that source. No edit or
   repin of the existing proof branches.
2. On a new diagnostic-only branch rooted at that exact candidate,
   obtain the **net** source delta from
   `git diff a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35 545a9df212478d94a977d1d0ad92de870cb9003e -- apps/zxsh/build.zig apps/zxsh/src/eval.zig apps/zxsh/src/eval_counts.zig`.
   The prep profiler is byte-identical to a0989 again, not part of the
   final overlay. Do not cherry-pick historical intermediate lifecycle
   or unrelated docs into final proof source.
3. Apply strictly, inspect every changed evaluator location against
   semantic integration, and reject or redesign any conflicting hunk.
   Reverify outer eval.run/runTest ownership, singleton list reuse,
   newList, extend, dispatch order, store/share/release classification,
   worker/stop/deadline/trace/coverage observations. Never alter fuel or
   interruption sequencing. Recompute actual blob digests and repeat
   AST plus enabled/disabled leaf tests on the new exact IR enum source.
4. Keep build-option plumbing isolated. Prefer the existing root
   `zxsh-build` graph over the earlier direct-package diagnostic.
   Its ordinary dependency construction already selects the package's
   default-off flag. Add an explicit diagnostic-only root option
   `-Dzxsh-eval-counters=true` only to the installation dependency's
   enabled arm, preserving the unchanged no-option/default dependency
   call for all other gate, cross, and trial paths. This is not a
   production root build change; do not merge it. Review the root graph
   after rebase because its helper signatures may have moved.

## Reuse the exact accepted baseline product

Instead of rebuilding three products, use the final reference's already
built independently reproducible native baseline product archive as one
arm, once the root confirms its exact source/graph, checksum, compiler,
ReleaseSafe/musl/native-tests profile and actual build settings.
Materialize exact baseline triplet only from its verified artifact.
Build the counter overlay twice in the identical root graph, with default
flag off and explicitly on, using the same controlled base revision
stamp as the reference (separate source tree and version-stamp receipts).
This avoids one redundant full build. If the reference baseline product
cannot be authenticated or its profile/environment cannot be matched,
hold; do not substitute an old a0989, direct package graph, or published
release product and pretend comparable feature-off code generation.

Verify static musl with the existing native verification helper. Record
full binary and executable .text digests. Equality of the default-off
section with the accepted baseline is required for the strong codegen
claim; a mismatch remains an explicit hold/attribution with actual
functional records retained. Run the existing bounded two-size
controller on the final exact triplet, with source/revision-bound
fixture inputs and fresh exclusive counter files. Revalidate exact
outputs, nested ownership, interruption and deadline behavior, raw
trace and native coverage. Preserve old a0989 raw matched timings as a
historical diagnostic only. New uninstrumented matched timing and any
production performance promotion require a quiet, exact-product host;
instrumented counters are not timing data.
