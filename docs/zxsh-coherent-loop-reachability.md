# Coherent conservative loop reachability

State: isolated source proposal on exact product source `a3d60b53ec097565583989b49cdc82098d3876d6` / tree `b1c0f857657b544e1191b337cc82f2a46adc8c78`. No new graph compile, no promotion.

## Actual focused evidence

Run 52567540251 built and admitted the exact a3d product (artifact 18166616299, ZIP SHA256 `8c3b83065b6045f2206c6d29f90b6d7ed1de8484b5e412c09c3003c7cf563b45`). The focused gate failed, not the build or verifier plumbing. Original lint 28/28 (ratchet held), direct applet 26/26. The 70 direct checker probes: 55 exact matches, 12 held unchanged, one held known crash, two unexpected differences (constructor Record label and unchanged wrong-UInt rejection with changed diagnostic). The optional Result upstream native test passed. [Full focused nonmatch receipt and independently admitted 10-case replay](evidence/zxsh-checker-focused-a3d60b53-failure.json) retain actual raw evidence.

The unchanged b293 checker-flow native test comprises ten subcases. Exact a3d artifact-only checker replay independently confirmed 5 match, including the formerly failing literal empty string. False-guard, impossible literal arm, unmatched match and short-circuit cases falsely accept; invalid deferred break refuses with missing-return rather than loop-no-break. The first narrow fix is correct but insufficient for the complete cluster.

## Source proposal

The exact pinned Rust flow implementation (`src/sema/check/stmt.rs` blob `43a9186faf035f06232816cc98495dff4f3135bb`) separates reachable breaks, continues, explicit exits, propagation and completion. Replace the coarse loop-only boolean walk with a private AST-only five-bit `LoopReach` summary. Sequence composition gates subsequent transfer on possible completion; alternatives union possible paths. Unknown syntax conservatively permits every possibility, so it cannot prove a transfer absent or a guaranteed return. Ordinary type/body/error/effect checking remains unchanged, including unreachable bodies. Do not reuse or alter the separate condition-insensitive dead-code `Flow`.

- Local literal Bool/negation/and/or recognizes only decisions following from already-known evaluated operands. Short-circuit prunes unreachable right operand and branches, never evaluating expressions at check time.
- Scalar match visits subject evaluation; only exact Bool/Int literal patterns and plain wildcard establish definite match or impossibility. Unknown patterns stay possible. Guards execute only along matching paths, and definitely caught arms stop later ones. Unmatched paths can complete.
- Nested loops consume their own break/continue, but not explicit return/exit or error propagation. For literal Str/Bytes/List sources, cardinality can be definite; an opaque source stays potentially fallible (checked Result/Stream effects are not available to this AST-only proof). Literal empty list splices are included only when cardinality really is empty; no lowering-crash fix elsewhere is claimed. Unknown names, ranges and complex pipeline/comprehension semantics remain conservative.
- Deferred bodies cannot transfer break/continue/return. Body checking still occurs; possible error propagation from a reachable ordinary defer counts only when its scope can leave. Error-only defer cannot invent an exit.
- Preserve the existing unconditional-loop divergence result; additionally infer no loop fallthrough only when a known-true condition has no possible reachable break under the new conservative summary. This prevents the invalid deferred break from creating an unrelated missing-return diagnostic.

The optional broad Ok diagnostic amendment retains the previously proved solitary/plain/no-fixes/no-notes guard and same argument checking. It frames the Result label using the existing payload's canonical display (including `Record` rather than an expanded anonymous record), and leaves the known Int→UInt checked conversion mismatch untouched. No change to constructor acceptance, dynamic boundaries, or nested diagnostics.

Proposed checker blob `d53a043dcb0634ee27ece784db57a63d8fe1e942`; Zig 0.17.1 parsed syntax through formatter stdin. No semantic build yet. This is not a full port of Rust's checked-flow, cardinality and exhaustiveness machinery.

## Bounded verification

[New 34 raw checker oracle witnesses](evidence/zxsh-coherent-loop-reachability-oracle.json) were run on actual b293 and 1e120 Rust products: 17 accepts / 17 refusals, all statuses agree. They cover known/unknown scalar patterns and guards, literal negative/Bool subjects, guarded later arms, skipped and possible right operand breaks, unreachable sequence transfer, inner-loop transfer consumption, deferred invalid/valid transfers, caught and uncaught propagation, and literal splice cardinality. They are checker-only: do not execute any looping source.

Once this exact source is reviewed and build capacity is authorized, run one focused graph build. Recheck all 10 original upstream subcases, both unchanged native IDs, the existing 36+34 direct ledgers and these 34 new controls, then original applet 28+12+14. Compare exact status and diagnostic contracts; distinguish held older gaps, especially bound-name/range cardinality, standalone for-return, and the UInt conversion gap. Any remaining false acceptance or unexplained diagnostic change remains a failure. No baseline/selection changes or broad matrix from this isolated proposal.
