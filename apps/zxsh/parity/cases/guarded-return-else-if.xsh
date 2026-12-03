type Row = {name: Str}
pure read(row: Row, skip: Bool) -> Any {
  if skip { null } else if false { null } else if "version" in row { row.version } else { null }
}
let rich = {name: "x", version: 7}
let row: Row = rich
let _ = read(row, false)
