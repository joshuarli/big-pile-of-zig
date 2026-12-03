error E = Bad
error F = Bad
type A = Result[Int, E]
type B = Result[Int, F]
proc ea() [error] -> A { Ok(1) }
proc fb() [error] -> B { Ok(1) }
type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure read(row: Row) -> Any { if "value" in row { row.value |> project(_) } else { null } }
let rich = {name: "x", value: ea()}
let row: Row = rich
let v = read(row)
let other: B = fb()
assert v != other
