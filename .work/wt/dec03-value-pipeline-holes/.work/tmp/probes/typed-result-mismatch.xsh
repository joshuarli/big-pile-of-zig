error Trouble = Bad(message: Str)
error Other = Bad(message: Str)
type Wanted = Result[Int, Other]
type Source = Result[Int, Trouble]
type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
proc problem() [error] -> Source { Err(Trouble.Bad("retained")) }
let rich = {name: "x", version: problem()}
let row: Row = rich
let got = read(row)
let recovered = got.require(Wanted)?
assert false
