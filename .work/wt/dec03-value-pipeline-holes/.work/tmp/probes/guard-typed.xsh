error E = Bad
 type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { row.version } else { null } }
let rich = {name: "x", version: E.Bad()}
let row: Row = rich
let _ = read(row)
