type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { row.version } else { null } }
let a = {name: "x", other: "ok"}
let row: Row = a
assert read(row) == null
