# Origin: BPOZ-258, XSH 2c92eebef src/runtime/eval/lowered_run.rs:3922-3940 and tests/xsh/resource-ownership.xsh:214-228: a list literal of Int-field records enters a List of a UInt-field record type, checked at run time.
type Row = {name: Str, count: UInt}
let good = {name: "a", count: 2}
let rows: List[Row] = [good]
print rows[0].count
let count = -1
let bad = {name: "b", count: count}
let more: List[Row] = [bad]
print more.len()
