proc keyed(values: Map[UInt, Str], key: Int) [io] -> Str { match try { let copy: Map[UInt, Str] = {item: "valid" for item in [key]}; copy.values()[0] } { Ok(s) => s; Err(_) => "local" } }

proc main() [io, error] {
  let values: Map[UInt, Str] = {[1]: "one"}
  print (try { keyed(values, 1) } ?? "unexpected")
  print (try { keyed(values, -1) } ?? "captured")
}
