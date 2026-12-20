proc built(key: Int) [io] -> Str {
  let values: Map[UInt, Str] = {item: "built" for item in [key]}
  values.values()[0]
}
proc main() [io, error] { print (try { built(-1) } ?? "caught") }
