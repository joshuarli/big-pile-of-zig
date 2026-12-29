# Plain whole-Result success-constructor diagnostic

Status: isolated source-only proposal from exact combined `6004364f498fcf6badcc3744778751944e47bbf5`. No candidate compilation or qualification; no frozen product, selection or canonical changes.

The unchanged b293 test `tests/xsh/result-contexts.xsh::test_optional_result_constructor_preserves_other_payload_contracts` (blob `91f72decf04eabaa64f14a6aaca6f103f0fcb8ba`) contains four successful constructor cases and a fifth negative script:

```xsh

proc wrong() -> Result[List[Any]] { Ok("wrong") }
let _ = wrong()
```

Both combined 600 reports at run 52557248060 (artifacts 18160933269/18162302390) correctly reject with `check.type-mismatch`, but report line 2 column 40; actual Rust reports column 37. This is diagnostic attribution, not a false acceptance. The ordinary broad Result success-constructor branch checks via `checkArgAs`, whereas optional and typed Result paths already attribute their incompatible whole Result to the constructor. Actual Rust's label is `expected Result[List[Any], Error], found Result[Str, Error]`.

The isolated correction invokes the **same** `checkArgType(payload, item, .expression)` as the existing `checkArgAs`. It then reframes a diagnostic solely if there is exactly one new plain type-mismatch on the whole payload's exact span, closed and incompatible actual/expected types, an exact ordinary payload mismatch label, and no secondary locations, notes, help, fixes or migration edits. Change only the finding's primary span and display label to describe the whole Result. Nested argument/record/list/branch findings, dynamic boundaries, actionable edits, existing optional/typed Result branches and all typechecking semantics stay unchanged. This is deliberately not a general Result diagnostic rewrite.

The [witness ledger](evidence/zxsh-broad-ok-diagnostic-span.json) records 34 direct checker-only programs on exact Rust b293 and 1e120 (8 accept, 26 refuse; all statuses agree) and historical 5e388 for attribution. In particular, ordinary wrong Int/List/name/call/null/union results require constructor attribution, while nested list-item diagnostics remain inner; branches, record field and dynamic Any failures preserve their structure. Successful empty/sum/optional/pretyped cases exercise the unchanged argument check. Broader dynamic Any label locations and multiple diagnostics on some block/record mismatches are held rather than rewritten; the historic UInt mismatch remains a separate semantic issue. The raw exact negative witness also lives at `apps/zxsh/parity/cases/broad-ok-diagnostic-span.xsh`.

Source blob `ea8c119af5d3f7c07403c6b8601a740fb49d4620` only; the combined source with the independently reviewed literal-empty-loop +8-line fix is blob `d2e9b19f157f5ab9e7f2c1375844efcc38901c80` (27 insertions, 1 deletion from exact 600). Both parse through pinned Zig 0.17.1 formatter; no build. When approved, use one exact combined build, run the unchanged upstream five-case test and all 34 ledger controls (never count status-only as full diagnostic pass). Compare exact diagnostics ignoring only path/timing trailers. Keep existing unrelated discrepancies visible, and fail on any new acceptance, lost preserved diagnostics or changed actionable edits. No equality-context patch is bundled.
