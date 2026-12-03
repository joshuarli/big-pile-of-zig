error Trouble = Bad(message: Str)
type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
let rich = {name: "x", version: Trouble.Bad("retained")}
let row: Row = rich
let got = read(row)
assert got == Trouble.Bad("retained")
