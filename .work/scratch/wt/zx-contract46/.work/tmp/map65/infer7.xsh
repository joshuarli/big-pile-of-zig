proc keyed(values: Map[UInt, Str], key: Int) { let copy: Map[UInt, Str] = {item: "one" for item in [key]}; copy.values()[0] }

proc main() [io] {
  let values: Map[UInt, Str] = {[1]: "one"}
  for key in [1, -1] {
    match keyed(values, key) {
      Ok(_) => print "ok"
      Err(error) => print f"err {error.message}"
    }
  }
}
