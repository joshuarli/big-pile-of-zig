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
on that same triplet in both fixtures. The first fixture additionally runs
controls, paired selection, sweep, pinned Buildlib, pinned Stuff Repomod,
archive and endings gates. Every original status is retained (including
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
