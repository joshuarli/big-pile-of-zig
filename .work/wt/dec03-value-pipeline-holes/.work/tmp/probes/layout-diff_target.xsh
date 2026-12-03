type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
pure project(value: Any) -> Any { value }
type Other = {other: Str}
let a = {other: "x", extra: 5}
let x: Other = a
let b = {name: "y", version: 7}
let y: Row = b
assert read(y) == 7
