# BPOZ-291 written context/resource scope tooling

This isolated source change is based on exact de4b2a8035932d519b433e373cb469d7e4da81b3.
No command dispatch, evaluator, parser, shared graph, canonical reference, or
ratchet changes.

Both actual full 6004364f native reports (artifacts 18160933269 and
18162302390, independently authenticated) agree that 37 of 43 grep-tool
tests pass and the two scope cases in this tranche are unsupported:

- tests/xsh/grep-tool.xsh::test_grep_and_refactor_context_scopes_preserve_input_body_and_scope_kind
- tests/xsh/grep-tool.xsh::test_grep_matches_a_resource_scope_in_statement_and_value_position

The pinned b293 reference tests reside in blob
b09d01e7f91157b95a245ba535e773ab1e65aab0. `oracle.json` records ten
actual direct command outputs from the verified native Rust XSHT binary
31195b588f95abbe7d0a9678a82fcfe165e9e5ca032b5eac3f4054b7f39a0b6c
with its pinned sibling XSH from a private temporary workspace, including
original source, exact stdout/stderr, status and resulting file bytes.

Match authored scope statements once by physical source span, whether
written directly or wrapped as a value expression. Scope kind, propagation,
resource name/order and input expressions are explicit. A sole body
metavariable binds its real written single expression/context/resource
statement, including a nested context statement; no synthesized AST token
or guessed block text. Ordinary context replacements preserve the overlay's
written parentheses and bind body text from original spans.

Resource *refactor* is separately held: the actual Rust oracle in
`resource-name-rewrite` reports success but writes literal NAME/EXPR/BODY
into the file. This is not replicated. The requested resource grep cases
are still independently actionable. Scope bodies with multiple or
unadmitted statement forms, tempdir operations, and the other four
unresolved grep IDs remain held. No broad grep or formatter claim.

The refactor/grep file-level test uses the unchanged actual output
fixture. Pure matcher units verify source-span binding and nested
replacement, with resource refactor refusal and scope-kind/propagation
negative controls. Full native product replay remains a separate gate.
