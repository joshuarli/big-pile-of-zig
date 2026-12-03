error Trouble = Bad
type Row = {name: Str}
proc problem() [error] -> Result[Int, Trouble] { Err(Trouble.Bad()) }
pure read(row: Row) -> Any { if "version" in row { row.version } else { null } }
let rich = {name: "x", version: [problem()]}
let row: Row = rich
let _ = read(row)
