# Candidate reporting proof (review only)

This is a separate proof driver, not a modification of the canonical parity
gate, reference inventory, pin, or historical ratchet. The previous native
gate ran to completion on candidate-second, returned 1 (the documented open
gaps and one newly matching case), and prevented its dependent frontier from
running. The exact prior observed per-ID partition is in
`.github/proof/evidence/52219971823-candidate-second.gaps.tsv`; it is not
the unavailable historical #198 candidate partition and must not become a
guessed allowlist.

Before activating this driver, the coordinator must reconcile the final
candidate source, review its exact tree, and change CANDIDATE_REVISION in the
workflow to that clean SHA. The staged draft intentionally retains the old
experimental 5ede5607 source value; do not activate it as if current main
were already reconciled. The sole activation branch remains
`proof/zxsh-b293-qualify`; this draft branch must not run a workflow.

Two independent native Linux x86-64 musl jobs use independently retained
source-built Rust artifacts. Each builds one native-test ReleaseSafe ZXSH
triplet with the source revision forwarded. Actual non-release executables
and digests are archived before any gate, bound to the BPOZ tree, frozen Rust
target, target triple, mode, runner, run and attempt. They are not published
release products. The original native and frontier gates run independently
on that same triplet in both fixtures. The first fixture additionally runs controls, paired selection, sweep,
archive and endings; the second runs pinned Buildlib and Stuff Repomod. Every original status is retained (including
native exit 1); a nonzero original exit leaves the job failed. The aggregate
can still inspect the artifacts with an explicit always-run condition.

The proposed 240-minute timeout is a conservative draft ceiling for the
serial independently collected gates; review runner availability and timing
before activation. No extra candidate compile is needed for downstream
reproduction. Actual failure evidence is kept from the original runner,
not merely per-ID hashes. Reuse the archived experimental executable only
with the exact recorded source and b2930301 reference; it is not the
6aa5a740 canonical baseline.

The aggregate independently verifies clean exact candidate source/tree, both
complete 18,939-ID native inventories, exact product bytes, two distinct
runner and fixture identities, equal per-ID categories, unchanged 17,774
protected IDs, the 16,797 old ratchet and the exact 11 reviewed removed IDs.
It rejects newly unmeasured cases other than the explicitly identified
BPOZ-328, unknown/rejected/extra/missing classifications, inconsistent
counts, growth beyond the historically reported open-gap totals, an
unexplained native exit, or any non-native gate failure. It checks the
pinned source reference receipts, paired and sweep outcomes and consumer
product hashes. Its new observed partition is a separate artifact for the
owner's review, not approval, a generated canonical ratchet or promotion.
Native gate status remains unchanged.

Source-only validation: shell syntax; workflow YAML parser; Python syntax;
six native validator controls using the authenticated second-run receipt and
an explicitly mocked frontier (actual frontier was not produced). The
original known-gap native receipt was accepted only with rc1, while false
green, missing file, duplicate file, protected loss and false totals were
refused. No fresh runner or native compiler result is asserted for this
draft.

## Follow-up review

Each native/frontier/controls/paired/sweep run writes its original receipt and
failure evidence into a distinct `gate-receipts/<gate>` directory immediately
after the run. The exact mode's unique receipt is required; duplicate or
missing receipts fail the aggregate, and no later gate can overwrite a
prior report. Every gate after build also records the actual source-build
triplet SHA-256 list before and after invocation in distinct
`gate-products/<gate>.{before,after}` receipts; the aggregate requires exact
agreement with the independently archived triplet and the receipt's exact
installed product path. A corrupted/missing product is refused before the
gate rather than executed, with explicit status and log. Archive, ZXSH archive
and endings are separate same-source build/test targets; their receipts
confirm the archived trio did not mutate, not that the unit tests themselves
execute that trio. These checks are source-only pending native execution.

## Early experimental executable artifact and balanced runners

The prepare step builds each exact native-feature ReleaseSafe triplet only
once, checks its exact source version and runs the same native static ELF/musl
admission checks before immediately uploading `zxsh-proof-products-first`
and `zxsh-proof-products-second`. These are **unqualified experimental
binary artifacts**, not release, promotion or native semantic success.
The gates step resumes the same labelled container ID, runner/run/attempt,
clean source checkout, immutable reference and installed triplet after
rechecking all provenance and hashes. No rebuild or fallback is allowed
between the two steps. An explicit always-run cleanup removes only that
proof's exact labelled fixture ID. A hard hosted job teardown remains the
runner's responsibility.

Both runners independently run native and frontier. First runs
controls/paired/sweep/archive/ZXSH-archive/endings; second runs the pinned
workflow-lint cache control, Buildlib and Repomod. The two early archives
retain actual product bytes and metadata; later evidence archives omit
duplicate product bytes. The aggregate independently binds early and late
metadata and exact bytes, checks the strict gate assignment and each
before/after hash, and keeps the job's original failure status. Early
artifacts enable exact local reproductions while long native tests run,
without waiting for an unrelated gate or adding another build. The
workflow's source pin is still a draft value pending coordinator review.

Validation is source-only: the full outer shell and inner heredoc parse,
Python aggregate AST parses, and workflow YAML parses with the prepare /
early-upload / gates / report-upload / always-cleanup steps. No activation
or native results claimed.

## Exact final source candidate (review hold)

Current main 9decd4a6cbade1e78235ef3d85b0fccfa15f2ba6 (tree
58cae880248f8901cadfda3ba50c90dcede02c0e) contains the reviewed #215 and #216
landed trees; each equals its tested synthetic merge tree. Canonical side
`campaign/zxsh-b293-reconcile-final` commit
4d4a7908ff2d62ea9997899af341245d2656a45a tree23f1a8ae8482178cc9308f9d85420f3a33a76fd6
retains the current canonical 6aa5a740 pin. The only conflict between the
exact #198 delta and newly landed main was `build.zig`; its two disjoint
proof hunks were retained against the newer root build APIs. Separate
hygiene commit 332dff0a removed exactly the accidentally tracked generated
CPython bytecode blob 3359c273. All other source/records were preserved
by independent Merkle comparison.

Isolated pin-only candidate `proof/zxsh-b293-candidate-final`:
a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35, tree 5a03b1b766cc8b6379b568dc2dea16c69929cd17.
The workflow requires both exact revision and tree on checkout for each
runner and the aggregate. This is the reviewed-source proposal; original
canonical main and #198 remain unchanged. The coordinator must verify the
final source and explicitly authorize moving the activation ref. No
activation from this draft branch.

### Prepare bytecode hygiene

The native source gate and inventory scripts explicitly disable Python
bytecode. The separate early ABI check imports `zxsh_native` directly,
so it also passes Python's `-B` flag. It then checks the exact source
checkout is still clean before succeeding. This prevents generated
`scripts/__pycache__` from contaminating the source-bound gate phase.
No source candidate, reference, product flags or gate semantics changed.
The already-started proof run retains its original workflow/behavior;
a dirty-source refusal must be recorded as such, never bypassed.

### Frozen candidate execution, not reproducible-build qualification

Run 52231748720's two exact source builds produced different zxsht full bytes
(only nonallocated compiler-generated anonymous symbol strings differed; all
loadable segments/debug bytes and the other two products agreed). The first
build's original artifact 18023654482 is frozen, outer SHA-256
18d759c712768ddff818d679f9ef0a9ef91f7e6b6b54ee53f8013d1d3b8b784d.
Both new runners independently verify and restore its exact native-feature
ReleaseSafe triplet at the same build graph install location in the exact
a0989 source and tree. The graph actually produced those bytes from the
identical checkout, so the existing candidate-from-build origin remains
accurate; there is no substituted release, source change, or rebuilt artifact.
The original producer metadata, ABI receipt and checksums are preserved
verbatim and separate from the new distinct execution runner identities,
and every gate binds the actual exact triplet. The prepare phase reports
artifact-admission, never a fictitious local build. Source-level archive
and endings tests retain their independent build/test targets. Both source
Rust archives and all individual protected and gap gates are unchanged.

Full-byte reproducibility is a separate open compiler defect, not an
assertion of this proof. No strip/postprocessing or hash waiver is made.
The aggregate still requires two fresh independent agreeing executions
of the one exact product, all documented non-native gates and zero
protected losses. Native gap exit status remains visible.
