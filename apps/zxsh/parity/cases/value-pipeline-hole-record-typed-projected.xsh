error Trouble = Bad(message: Str)
type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
let rich = {name: "x", version: Trouble.Bad("retained")}
let row: Row = rich
let got = read(row)
assert got == Trouble.Bad("retained")
let safe_rich = {name: "safe", version: 7}
let safe: Row = safe_rich
assert read(safe) == 7
