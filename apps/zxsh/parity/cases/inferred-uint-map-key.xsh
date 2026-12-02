pure read(values: Map[UInt, Str], row) -> Result[Str] { values.get(row.key) }
proc main() [io, error] {
  let values: Map[UInt, Str] = {[0]: "zero"}
  let key: UInt = 0
  print read(values, {key})?
  print read(values, {key: 0})?
  print values.get(0)?
}
