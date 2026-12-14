type Row = {name: Str}
proc retained(row, value) { let _ = row?.name; value }
let ok: Result[Row, Str] = Ok({name: "demo"})
let fail: Result[Row, Str] = Err("outer")
let nested: Result[Result[Row, Str], Str] = Ok(Err("inner"))
assert retained(ok, Err("inner")) == nested
assert nested == retained(ok, Err("inner"))
let failed: Result[Result[Row, Str], Str] = Err("outer")
assert retained(fail, Err("inner")) == failed
