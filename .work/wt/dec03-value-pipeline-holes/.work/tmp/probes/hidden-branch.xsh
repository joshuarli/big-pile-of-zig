error Trouble = Bad
type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { row.version } else { null } }
print "visible"
let rich = {name: "x", version: Trouble.Bad()}
let plain: Row = {name: "y"}
let row: Row = if true { rich } else { plain }
let _ = read(row)
