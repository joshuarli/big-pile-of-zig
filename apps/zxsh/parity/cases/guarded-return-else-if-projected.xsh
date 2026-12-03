type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure read(row: Row, skip: Bool) -> Any {
  if skip { null } else if false { null } else if "version" in row { row.version |> project(_) } else { null }
}
let rich = {name: "x", version: 7}
let row: Row = rich
assert read(row, false) == 7
assert read(row, true) == null
