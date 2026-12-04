pure keep(value) { value }
let expected: Result[Int, Str] = Err("opaque")
assert keep(Err("opaque")) == expected
assert expected == keep(Err("opaque"))
let constructed = keep(Err("opaque"))
let alias = constructed
assert alias == expected
assert keep(Err("different")) != expected
pure compared(error: Str) -> Bool {
  let target: Result[Int, Str] = Err(error)
  keep(Err(error)) == target
}
pure reversed(error: Str) -> Bool {
  let target: Result[Int, Str] = Err(error)
  target == keep(Err(error))
}
pure aliased(error: Str) -> Bool {
  let target: Result[Int, Str] = Err(error)
  let made = keep(Err(error))
  let alias = made
  alias == target
}
assert compared("body") and reversed("body") and aliased("body")
