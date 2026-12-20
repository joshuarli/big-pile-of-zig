proc keyed(values: Map[UInt, Str], key: Int) [io, error] -> Str { let copy: Map[UInt, Str] = {item: "built" for item in [key]}; copy.values()[0] }

proc main() [io, error] {
  let values: Map[UInt, Str] = {[1]: "one"}
  print (try { keyed(values, 1) } ?? "unexpected")
  print (try { keyed(values, -1) } ?? "captured")
}
