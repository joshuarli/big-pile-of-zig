pure read(values: Map[UInt, Str], row) -> Result[Str] { values.get(row.key) }
let values: Map[UInt, Str] = {[0]: "zero"}
let _ = read(values, {key: "not an integer"})
