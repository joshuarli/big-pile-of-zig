pure read(values: Map[UInt, Str], row) -> Result[Str] { values.get(row.key) }
proc main() [io, error] {
  let values: Map[UInt, Str] = {[0]: "zero"}
  print read(values, {key: -1})?
}
