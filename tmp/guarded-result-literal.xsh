type Row = {name: Str}
proc retained(row) { let _ = row?.name; Err("inner") }
let ok: Result[Row, Str] = Ok({name: "demo"})
let outer: Result[Result[Int, Str], Str] = Ok(Err("inner"))
assert retained(ok) == outer
