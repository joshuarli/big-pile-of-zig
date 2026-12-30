# BPOZ-339 direct equality witnesses: scoped rejection classification

Evidence only; source and acceptance unchanged. Actual shared source
`781550737e2086ba01a4cb55d1d56ea2b270770e`, checker blob
`dcc6174e224501519b00fdd705ed17518ae8c801`, actual raw graph
52679531269 artifact18213155736 retained at ac6bd914. Direct21 exact
output comparison: 9 matches, 12 mismatches. Both Rust b293 and current
1e agree on every one of the 21 oracle rows.

## Three different, safely refused structural negatives

| ID | Literal RHS record | actual candidate | both Rust references |
| --- | --- | --- | --- |
| extra-field | `{path:"tool", imports: [], extra: 2}` | unsupported at 4:8 whole equality | type-mismatch at 4:19 RHS |
| wrong-field-extra | `{path:"tool", imports: [], extra: []}` | same | same |
| wrong-field | `{path:"tool", others: []}` | same | same |

All compare a closed `nodes(): List[{path:Str,imports:List[Import]}]`
against a fresh literal RHS. Each arm exits 2 with no stdout.
Neither negative accepts or changes data.

Actual C check `equalityRecordEmptyLists` 26803–26835 recurses through
only literal list/record structure and only supplies peer context to
empty lists. Its record branch at 26823–26831 demands exact nonnominal
record field count/names and no duplicates before supplying any empty
leaf context. For the three negative witnesses that guard correctly
declines. The empty list then retains an open inferred type in actual
`checkList` 19324–19352. The equality is deferred at 27590–27593, and
`check` final deferred-equality pass 2385–2393 emits unsupported at the
whole equality for open or incompatible operands. Thus these are
diagnostic-classification gaps rather than a reason to accept any new
material conversion or propagate peer types into invalid record shape.

## Future narrow negative-only experiment (not authorized here)

Prove a record-shape mismatch independently of unresolved fresh empty
list *element* types, only for a closed, plain nonnominal left List/Record
shape and exact literal RHS without dynamic/spread values or duplicate
fields. Inspect the actual literal AST and its already-resolved peer
record field names/count; mismatch iff known missing/extra/wrong
record field shape is independent of any potential type of a fresh
empty element. Do not add peer-context entries into a mismatching shape.
Retain normal checking of both operands and any earlier diagnostic or
type/ownership error; if the mismatch is the sole remaining relevant
error and the deferred equality is otherwise open only because of
those fresh leaves, issue the existing scoped RHS type-mismatch class
and span. No global solver change, no broader type annotations, no
changes to nominal/material/spread/bounded/optional/list invariance,
and no source-execution acceptance. If exact comparator label requires
generic List[Record], address only the exact new rejection surface
under review; do not globally simplify the more informative structural
type printer.

Qualify against all 21 unchanged direct cases, not a reduced subset,
plus wrong shape in both field orders, duplicate/nonliteral/spread,
nominal types, optional/bounded material and nested mismatches. Preserve
all 12 existing negatives refusing with no stdout, all exact prior
positive/negative behavior and original source spans. Additional
earlier material error must remain first; no extra diagnostic if
ordinary checker already explains it. A source/AST model is not a
candidate execution. These three repairs alone cannot claim graph
closure or promotion: seven known exact diagnostic-label differences
and two valid left/both fresh cases remain independent held work.

The other seven negative rows already match both references' status,
type-mismatch code and original RHS location; their detailed structural
type labels differ from generic Rust List[Record]. Preserve strict raw
comparison and record as display-contract disagreements, not equivalent
passes. Two valid left-empty/both-empty cases still refuse; no widening
from this negative classification. Keep direct gate strict and both
current graph9 scope/version/root holds from the adjacent evidence.
No checker edits, CI, or promotion.
