proc keyed(values: Map[UInt, Str], key: Int) [io] -> Str { if key in values { "present" } else { "absent" } }

proc main() [io, error] {
  let values: Map[UInt, Str] = {[1]: "one"}
  print (try { keyed(values, 1) } ?? "unexpected")
  print (try { keyed(values, -1) } ?? "captured")
}
