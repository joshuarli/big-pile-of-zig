proc keyed(values, key: Int) { let _ = values.get(key); "one" }

proc main() [io] {
  let values: Map[UInt, Str] = {[1]: "one"}
  for key in [1, -1] {
    match keyed(values, key) {
      Ok(_) => print "ok"
      Err(error) => print f"err {error.message}"
    }
  }
}
