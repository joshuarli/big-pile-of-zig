error Trouble = Bad
type Row = {name: Str}
pure read(row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
pure project(value: Any) -> Any { value }
print "visible"
let rich = {name: "x", version: Trouble.Bad()}
let row: Row = rich
let _ = read(row)
