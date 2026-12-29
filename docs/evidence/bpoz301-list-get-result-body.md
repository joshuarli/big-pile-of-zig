# Fused list-get Result body: source candidate, default boundary held

Scope: BPOZ-301 semantic closure, from exact convergence revision
6004364f498fcf6badcc3744778751944e47bbf5 (tree bcc5016a0c6bcd3673d0d98bfb4f53ae90160354).
This is not a qualification or closure receipt. The source candidate has not
been compiled; promotion requires independent native qualification.

## Observed divergence and root cause

Both actual qualification reports identified the upstream
`tests/xsh/in-place-error-parity.xsh::test_method_failure_in_enclosing_expressions`
default-expression missing call frame. The pinned input blob is
8814933fc84f44b9e366e00de9605b21ce5969bd. The original six body-enclosing
expressions pass; the final default fails. The exact reference and final600
binary/artifact digests, direct independent cases, statuses, normalized
diagnostics and raw output hashes are recorded in the adjacent JSON receipt.
The original qualification captured correct default origin but omitted
the real caller frame.

The independent direct probes uncovered a separate ordinary function-body bug:
`read([])` should return an observable Err when `read` returns ordinary
Result[Int]. A fused `list.get(index)?` classifies its out-of-bounds failure
as a runtime label, which `captureFailure.observed_error` cannot turn into
an ordinary result. This exits 3 instead of returning Err; repropagation from
an observed explicit result should start its history at the later question
mark, not retain the original frame. An equivalent parse-int body already
has this behavior through the canonical ordinary failure kind.

The existing fused opcode has an unused d field. Use one explicit verified
mode for real ordinary Result-returning pure/proc bodies (including imported
functions), excluding the inlined default context, synthetic default frames
and worker callbacks. Ordinary out-of-bounds failures now use the existing
canonical ResultFailureKind.index_out_of_bounds; do not introduce a new
payload, synthetic frame or special recovery path. The verifier only admits
the explicit mode in an ordinary Result body and rejects unknown modes;
the existing general paired-span invariant remains intact. The successful
list read instruction sequence and branch are unchanged; no new opcode or
cache schema. The prepared cache identity is revision/executable-bound.

Twelve native unit controls are staged using direct Rust reference outcomes:
eager diagnostic, observed Err, repropagated Err, context message, nonempty
success, try-catch, nested real frames, plain fatal boundary, unrelated typed
payload, pure observer, and two existing parse-int controls. The separate
verifier test covers ordinary/default/plain lowering and mutation refusal.
The direct imported eager/observed reference controls are also in the JSON
receipt for independent product replay. No native source-candidate result is
claimed. The pure-observer direct final600 baseline was not run.

## Independent default-provenance hold

A blanket runtime-to-ordinary classification is wrong for default argument
expressions because they execute in another enclosing function when inlined.
`lowerArgumentDefault` tracks the logical callee owner and original call span
in DefaultReturn, but the fused list-get and parse-int paths bypass the
existing default-return branch of propagateResult. That branch currently
constructs a returned Err and jumps to the call exit; it does not record the
logical origin/history. It is not sufficient by itself to fix all defaults.

Direct reference cases require actual callpath retained for an unobserved or
immediately propagated failure (including nested defaults and imported
callees), but cleared at the point where a result is observed as data and
later repropagated. A plain callee's default failure remains fatal with its
actual caller excerpt and must not become an observed Result simply because
its surrounding evaluator frame returns Result. An explicit supplied argument
must bypass the default; the existing try boundary must still work.

Follow-up: represent the logical call boundary using the actual owner and
call span through default lowering, honoring static, callable and imported
invocation ownership. Prefer a common typed default-failure route that
retains the real callee origin through eager propagation, converts only at
a true observation/try boundary, and discards captured historical call
context when returning the observed error as data. Verify the same plain
fatal boundary, correct source identity, exact nested frame ordering without
duplicate or synthetic declaration frames, lazy omission checks, and all
existing selected regressions. Do not merely append the apparent missing
frame to displayed diagnostics. Once that coherent default route exists,
revisit the explicit fused-body mode and remove it if equivalent canonical
semantics can be encoded without success-path overhead.

The default-specific failure, including the original missing-frame test,
remains unresolved. Keep the separate source candidate and default
follow-up distinct; no pin, protected ratchet, or live PR changes. Measure
body-path performance separately before promotion if a hot-path change is
required by the complete default solution.
