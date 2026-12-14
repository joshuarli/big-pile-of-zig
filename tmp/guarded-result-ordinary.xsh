type Row = {name: Str}
proc retained(row, value) { let _ = row?.name; value }
let ok: Result[Row, Error] = Ok({name: "demo"})
let result: Result[Str, Error] = retained(ok, "value")
assert result == Ok("value")
let fail: Result[Row, Error] = Err(error.failure("outer"))
if let Err(value) = retained(fail, "value") { assert value.message == "outer" } else { assert false }
