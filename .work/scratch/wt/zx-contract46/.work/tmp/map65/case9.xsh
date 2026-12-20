proc keyed(values: Map[UInt, Str], key: Int) [io, error] -> Str { let copy = values.set(key, "x"); "ok" }

proc main() [io, error] {
  let values: Map[UInt, Str] = {[1]: "one"}
  print (try { keyed(values, 1) } ?? "unexpected")
  print (try { keyed(values, -1) } ?? "captured")
}
