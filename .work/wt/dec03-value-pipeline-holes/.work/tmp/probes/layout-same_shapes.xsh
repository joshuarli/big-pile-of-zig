type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
pure project(value: Any) -> Any { value }
let a = {name: "x", version: 8}
let x: Row = a
let b = {name: "y", version: 7}
let y: Row = b
assert read(y) == 7
