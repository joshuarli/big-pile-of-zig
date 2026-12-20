proc keyed(values: Map[UInt, Str], key: Int) [io] -> Str { let copy: Map[UInt, Str] = {item: "valid" for item in ["oops"]}; copy.values()[0] }

proc main() [io, error] {
  let values: Map[UInt, Str] = {[1]: "one"}
  print (try { keyed(values, 1) } ?? "unexpected")
  print (try { keyed(values, -1) } ?? "captured")
}
