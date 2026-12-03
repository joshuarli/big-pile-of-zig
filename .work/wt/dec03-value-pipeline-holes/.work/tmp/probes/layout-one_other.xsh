type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
pure project(value: Any) -> Any { value }
let a = {name: "x", other: "ok"}
let row: Row = a
assert read(row) == null
