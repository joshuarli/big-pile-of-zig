proc keyed(values: Map[UInt, Str], key: Int) [io] -> Str { let copy: Map[UInt, UInt] = {item: key for item in [1]}; "ok" }

proc main() [io, error] {
  let values: Map[UInt, Str] = {[1]: "one"}
  print (try { keyed(values, 1) } ?? "unexpected")
  print (try { keyed(values, -1) } ?? "captured")
}
