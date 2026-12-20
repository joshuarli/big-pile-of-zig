proc built(key: Int) {
  let values: Map[UInt, Int] = {item: 1 / (item + 1) for item in [key]}
  values.values()[0]
}
proc literal(key: Int) {
  let values: Map[UInt, Int] = {[key]: 3}
  values.values()[0]
}
proc lookup(values: Map[UInt, Str], key: Int) [error] -> Str { values[key] }
proc main() [io, error] {
  let values: Map[UInt, Str] = {[0]: "zero"}
  print (try { lookup(values, -1) } ?? "caught")
  print (try { lookup(values, 0) } ?? "missing")
  print built(0)?
  print literal(0)?
  test.error_kind(built(-1), "schema")?
  test.error_kind(literal(-1), "schema")?
}
