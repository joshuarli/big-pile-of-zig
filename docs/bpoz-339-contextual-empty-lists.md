# BPOZ-339: fresh empty record fields in list equality

Status: isolated source proposal on the exact `acf287828320630b8c121a94069d80538362580b` tree. No candidate compile, execution, promotion, or change to canonical qualification.

## Exact gap

The current 1e120 Rust reference's unchanged `tests/xsh/module-graph.xsh` (blob `5f5d45c39507ed0e223c0321f1ef7fd92d6f378e`) passes 9/9 on Rust. The exact combined acf candidate checker refuses the file at line 151 with `zxsh.unsupported: \`==\` on an inferred type`. The proof is artifact 18160837752 from the exact archive 18159448214.

The actual comparison is:

```xsh
assert graph(root, ["tool.xsh"])?.modules == [{path: "tool.xsh", imports: []}]
```

Here `modules` is a concrete `List[Node]`, with `Node.imports: List[Import]`. Existing `emptyEqualityListShape` admits only all-empty list syntax. The RHS record has a material `path` field, so its fresh empty `imports` receives an unconstrained inferred item. Deferred equality rejects that open compound type. The material fields must not acquire the LHS record's type: list items remain invariant.

## Scope

The checker-only proposal traverses literal lists, literal spreads and matching structural record field names. It supplies closed list peers solely to exact AST nodes representing fresh nested empty lists under a record on the RHS of equality, while the LHS is a closed list. Existing explicit context remains higher-priority. Nonempty material expressions remain independently checked; no assignability, equality compatibility, IR, verifier, evaluator or runtime representation changes. No nominal-record, extra/missing/duplicate field, arbitrary expression, or nonempty-list widening is added. Both operands retain normal check order. The scope map is restored after RHS checking.

Left/fresh-empty and both-fresh-empty symmetry are intentionally held, not a claim of full parity. They require a principled post-inference refinement of exclusively fresh holes without reordered or repeated checking; the existing root empty-list and direct record paths remain untouched. Rust succeeds on both held cases. The existing actual Buildlib 588/588 + 10/10 qualification is separate and this source-only tranche does not block experimental publication.

## Oracle and next verification

The [exact raw witness ledger](evidence/bpoz-339-contextual-empty-lists.json) contains 21 direct scripts (9 successes, 12 checker refusals on both exact Rust b293 and 1e120), plus an executable reduced native test (1/1 each). The test is preserved in `apps/zxsh/parity/cases/bpoz339/equality-context/exact-shape-test.xsh`. Both products' hashes are in the ledger. Pinned Zig 0.17.1 formatter parsed the proposed file; preexisting baseline format drift was discarded from the patch. This is **not a compiled source qualification**.

When approved to build, first rerun the exact unchanged upstream 9-test file, checking whether the strict outside-root diagnostic difference remains, then stage the reduced native test as `tests/exact-shape-test.xsh` and run its one exact test ID. Rehydrate each direct source from the JSON ledger, execute against exact pinned Rust and candidate and compare status/stdout and normalized diagnostics. Report all residual mismatches, including left/both-empty, without silently weakening a refusal. Require the material UInt, optional, wrong scalar/list leaf, existing List invariance, independent list item, incorrect record field and dynamic Any controls to remain refusals. Do not mutate selection.tsv or score the held cases absent actual candidate proof. Full graph build and canonical promotion remain under coordinator control.
