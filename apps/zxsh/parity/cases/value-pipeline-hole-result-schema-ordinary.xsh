type Wanted = Result[Int, Str]
type Wrapper = {value: Wanted}
type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
proc problem() [error] -> Result[Int] { fail "bad" }
let rich = {name: "x", version: problem()}
let row: Row = rich
let wrapped: Any = {value: read(row)}
let checked = wrapped.require(Wrapper)?
print "accepted"
