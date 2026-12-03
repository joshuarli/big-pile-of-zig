error E = Bad
error F = Bad
type Wanted = Result[Int, F]
type Wrapper = {value: Wanted}
type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
proc problem() [error] -> Result[Int, E] { Err(E.Bad()) }
let rich = {name: "x", version: problem()}
let row: Row = rich
let got = read(row)
let wrapped: Any = {value: got}
let checked = wrapped.require(Wrapper)?
print "accepted"
