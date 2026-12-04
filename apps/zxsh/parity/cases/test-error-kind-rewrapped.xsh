pure computed(container) { try { 1 - 2 in container } }
let unsigned: Map[UInt, Int] = {[0]: 7}
match computed(unsigned) {
  Ok(_) => { assert false },
  Err(error) => {
    test.error_kind(Err(error), "schema")?
    print $error.message
  },
}
