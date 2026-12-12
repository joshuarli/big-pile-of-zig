proc keyed(values: Map[UInt, Str], key) { values.get(key) ?? "missing" }
proc main() [io] {
  let values: Map[UInt, Str] = {[1]: "one"}
  for key in [1, -1] {
    match keyed(values, key) { Ok(_) => print "ok"; Err(_) => print "err" }
  }
}
