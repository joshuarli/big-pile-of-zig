type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure read(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
let extra = {name: "x", other: "ok"}
let unrelated: Row = extra
let rich = {name: "y", version: 7}
let safe: Row = rich
assert unrelated.name == "x"
assert read(safe) == 7
