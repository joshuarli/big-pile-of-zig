Integrated: spike/ownership is fast-forwarded to d8410ab. The parent reran your v1+v2 recipes end to end on the coordinator Mac (exit 0). Master Status is PR #16 (parent-owned).

Next gate: O7b core, as master's roadmap "Delivery stages" row O7b defines it, on the fixed pilot (v1/v2 inventory; do not shrink it or mark a failing pilot case unsupported).
- Every valid pilot case accepted and every invalid one rejected under the right rule, no unproven result or known wrong acceptance in that inventory, including the multi-leaf stdx.btree variants (40- and 1000-key) and the independently authored client.
- No pilot result may depend on corpus-hash permissions or named-API branches in the checker; real opaque boundaries stay declared and audited. Work toward the O7 trust ceiling (23 -> at most 16).
- Measure summary reuse, fallbacks, visits, wall time and peak memory as the pilot grows.
- Keep all existing negative controls, including the five strict R4 wrong acceptances, visible and unweakened.

Start from spike/ownership at d8410ab (your branch is there). Review the parked spike/o7-loop-acceleration, spike/o7-summaries and spike/o8-values first: run their tests, and adopt only what you verify. Python checker and unit tests may run on this Mac (at most 2 concurrent processes; a ZXSH gate is running here) or on Lisa. A change to exported facts needs a new Stage 1 and captures on Lisa (you have the recipe; check disk first); a replay-only change can reuse capture-v19. Work in slices; commit each verified slice on spike/o7a-baseline and push it. Apply the two-attempt stop rule per slice and report the cause and retry condition if a slice stalls.

Report with the same structure as before plus per-slice results, and end with ACCEPTANCE: met or not met for O7b.