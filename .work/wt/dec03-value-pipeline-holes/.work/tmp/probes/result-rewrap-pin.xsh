error E = Bad
error F = Bad
type Wanted = Result[Int, E]
type Wrapper = {value: Wanted}
type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
proc typed() [error] -> Result[Int, E] { Err(E.Bad()) }
proc generic(e: Error) [error] -> Result[Int] { Err(e) }
let result: Result[Int] = match typed() { Err(e) => generic(e), Ok(v) => Ok(v) }
let rich = {name: "x", version: result}
let row: Row = rich
let got = read(row)
let wrapped: Any = {value: got}
let checked = wrapped.require(Wrapper)?
print "accepted"
