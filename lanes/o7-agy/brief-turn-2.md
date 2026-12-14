# Resume: O7b, next slices (coordinator direction)

Accepted: 4bd1806 is verified (air 402, score 34 locally) and spike/ownership is fast-forwarded to it. Your 1,000-key lower-bound analysis stands.

Direction: reorder. Do these next, in order, one verified slice per commit, pushed after each, all prior hard constraints unchanged (budget, trust ceiling, no named-API branches or corpus permissions, 112 historical exports, freed-pointer pair, five strict R4 wrong acceptances visible, unit suites pass, do not read spike/o7-independent-client):

1. ArrayList growth invariant that keeps retained pointers invalidated across growth. Target: the ArrayList-shaped unproven variants accepted, no new wrong acceptance.
2. Body-derived intern allocation and table effects. Target: move intern off 0/15.
3. Then design parametric whole-call summaries (symbolic in the changing key / bound) for put/getOrPut/widenExtremes/refitSpines, the reusable-summary route the O7b row names, rather than a B-tree-specific widened container invariant. Before implementing, check whether the intern and SQLite unproven variants share the same cause; prefer the design that closes the most families. Target: keys_1000 accepted within 200,000 visits.

Before each slice, classify the remaining 26 unproven variants by cause (one line each) so the slice choice is evidenced. Same stop rule: two failed attempts at a slice without a materially new approach, stop that slice, record cause and retry condition, and move to the next.

Report as before: per slice commits, measurements, variants by family, trust, controls, proof commands with exit codes, and ACCEPTANCE: met or not met for O7b.
