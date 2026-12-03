error Trouble = Bad(message: Str)
type Wanted = Result[Int, Trouble]
type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
proc problem() [error] -> Wanted { Err(Trouble.Bad("retained")) }
let rich = {name: "x", version: problem()}
let row: Row = rich
let got = read(row)
let recovered = got.require(Wanted)?
assert recovered is Err(Trouble.Bad)
