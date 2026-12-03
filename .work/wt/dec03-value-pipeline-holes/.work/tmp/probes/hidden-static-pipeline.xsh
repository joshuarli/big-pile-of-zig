error Trouble = Bad
type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
print "visible"
let rich = {name: "x", version: Trouble.Bad()}
let row: Row = rich
let _ = read(row)
