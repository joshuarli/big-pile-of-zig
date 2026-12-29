# Fused list-get Result body: source candidate, default boundary held

Scope: BPOZ-301 semantic closure, from exact convergence revision
6004364f498fcf6badcc3744778751944e47bbf5 (tree bcc5016a0c6bcd3673d0d98bfb4f53ae90160354).
This is not shipping qualification or closure. The source candidate subsequently
passed a bounded native in-process unit build; the original workflow admission
remains red solely because it demanded 2/2 tests despite Zig's two anonymous
tests. See bpoz301-list-get-result-body-native-unit.json for the independent
source-bound artifact admission, raw receipt ZIP, and compiler controls.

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
the explicit mode in a physical ordinary Result-returning pure/proc function
and rejects unknown modes; the existing paired-span invariant remains
intact. This is not proof of AST ownership: an inlined default may physically
share that same function. Lowering alone excludes the logical default origin,
including an omitted default inside a Result-returning caller; the added
control checks ordinary body mode 1 followed by default mode none in the
same physical function. An admitted mode still uses the existing ordinary
ResultFailureKind and recovery path for an ordinary Error payload, never an
unchecked typed payload, ownership reinterpretation, or new memory operation.
Incorrect logical classification could alter failure observation but cannot
manufacture a different typed payload or memory representation.

The successful list read instruction sequence and branch are unchanged; no
new opcode or cache schema. Specifically, unchanged prepared_cache.zig blob
8d27429c342dbef21dfa8667897df90ff0683fe1 hashes executable loaded bytes
(on Linux /proc/self/exe), includes that digest in buildKey and serialized
header, and rejects mismatched header digest in decodeAndValidate. Existing
tests already cover executable-digest mismatch, loaded-byte identity and
file-behind-executable changes. A changed executable's old prepared cache
cannot silently supply old lowering or modes. These are source-level checks;
the present candidate has not yet exercised a rebuilt executable's cache.

Twelve native unit controls are staged using direct Rust reference outcomes:
eager diagnostic, observed Err, repropagated Err, context message, nonempty
success, try-catch, nested real frames, plain fatal boundary, unrelated typed
payload, pure observer, and two existing parse-int controls. The separate
verifier test covers ordinary/default/plain lowering and mutation refusal.
The direct imported eager/observed reference controls are also in the JSON
receipt for independent product replay. The pure-observer direct final600 baseline was not run. The later exact native
unit build ran the two named filters plus the root and imported anonymous
tests, with actual 4/4 passes. Raw workflow admission stays red; the separate
receipt proves selection from the authenticated source inventory, actual
compiler arguments and pinned filter calibration, not from a per-name log.

The opt-in native unit-only step uses the actual tests.zig root and same
pinned package imports but no test_paths module. Those two selected tests
only prepare and execute source in-process or call the verifier; they do
not spawn shipping helpers. Do not use a fabricated helper path or run
unselected tests through this target. The ordinary test, test-focused,
build, install and CI graphs are unmodified. On a disposable native
x86-64/Linux runner, from the exact clean candidate checkout:

```sh
cd apps/zxsh
../../zig build test-list-get-result-body -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -j1 --summary all
```

The launcher pins Zig 0.17.1 and authenticates the payload via its repository
SHA256 manifest and payload digest. The driver is opt-in. The one hosted native unit run compiled and executed
the selected test root without any shipping executable prerequisites. Its
predeclared aggregate count predicate failed, retained unmodified in the
raw receipt. No shipping product qualification follows from this result.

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
