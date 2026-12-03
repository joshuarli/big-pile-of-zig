type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { row.version } else { null } }
let a = {name: "x", other: "ok"}
let x: Row = a
let b = {name: "y", version: 7}
let y: Row = b
assert y.name == "y"
