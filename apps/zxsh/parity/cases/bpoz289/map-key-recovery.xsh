pure get(values: Map[UInt, Str], key: Int) -> Str {
  match try { values[key] } { Ok(v) => v; Err(_) => "caught" }
}
proc lookup(values: Map[UInt, Str], key: Int) { values.get(key) ?? "missing" }
let values: Map[UInt, Str] = {[1]: "one"}
print (get(values, -1))
print (lookup(values, -1) is Err(_))
