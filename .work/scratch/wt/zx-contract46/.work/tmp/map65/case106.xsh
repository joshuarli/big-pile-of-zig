proc keyed(values: Map[UInt, Str], key: Int) [io] -> Str { type Item = {key: UInt, value: Str}; let copy: List[Item] = [{key: item, value: "a"} for item in [key]]; "ok" }

proc main() [io, error] {
  let values: Map[UInt, Str] = {[1]: "one"}
  print (try { keyed(values, 1) } ?? "unexpected")
  print (try { keyed(values, -1) } ?? "captured")
}
