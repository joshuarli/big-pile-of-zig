type Row = {name: Str}
stream numbers() [] -> Stream[Int] { yield 1 }
pure read(row: Row, skip: Bool) -> Any {
  if skip { null } else if "version" in row { row.version } else { null }
}
let rich = {name: "x", version: numbers()}
let row: Row = rich
let _ = read(row, false)
