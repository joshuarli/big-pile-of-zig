# Combined b293 reference qualification

This driver adapts the split native/evidence workflow at
`af92e9de453831faa45d53becaf2d14c4b1e0f9e`. Its only qualified source is
`4b885ddbf7ac9f9318550e5273f146de05db0b1e` (tree `7ef5d82b193510f0b67e6bd8d05a8655805d077a`). It is an
isolated steps 2–4 candidate, not a canonical pin/release decision. The current
canonical and #198 preparation pins remain 6aa5. Step 5 is a separate proposal
reviewed by the owner through `decision:BPOZ-338/reference`.

Native first and second on independent x86-64 Linux-musl runners restore the
same source-built artifact, verify actual binaries, preserve original raw gate
codes and bind each gate's outputs to the same products. The 18,939 reference
IDs, 17,774 candidate protected IDs, 16,797 old protected IDs, 11 reviewed
retirements and original case-selection denominators are unchanged.

First owns unchanged controls, paired, full sweep, original extraction/Zig
archive and endings gates. The one named curl scope checks the real pinned curl
8.23.0 proxy-parse diagnostic before native work and keeps the actual whole
sweep comparison. Eight extraction contract case markers must be present, not
inferred from a noisy build diagnostic. Second owns unchanged workflow-lint,
Buildlib and Repomod gates. Both own complete native and frontier receipts,
including any actual native nonzero residual status. A matrix job's nonzero
native status stays visible even if agreement of the recorded residual set
makes the isolated result eligible for owner review.

The immutable graph receipt and independently decoded targeted receipts are in
`evidence/`. They link the raw original artifacts and do not stand in for
these full gate results. The targeted worker proof's contended small-workload
timing was about 20% slower; it is not representative performance qualification.
No output of this workflow changes the canonical pin, protected set or owner
answer.
