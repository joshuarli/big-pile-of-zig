proc keyed(values: Map[UInt, Str], key: Int) [io] -> Str { let copy: List[{key: UInt, value: Str}] = [{key: item, value: "a"} for item in [key]]; "ok" }

proc main() [io, error] {
  let values: Map[UInt, Str] = {[1]: "one"}
  print (try { keyed(values, 1) } ?? "unexpected")
  print (try { keyed(values, -1) } ?? "captured")
}
