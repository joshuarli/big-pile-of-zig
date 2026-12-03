pure success(result) {
  if let Ok(value) = result { value + 1 } else { 0 }
}
pure failure(result) {
  if let Err(value) = result { value } else { "ok" }
}
pure present(value: Int?) {
  if let found = value { found + 1 } else { 0 }
}
proc choose(result) [] {
  if let Ok(value) = result { return value }
  0
}
let yes: Result[Int, Str] = Ok(7)
let no: Result[Int, Str] = Err("bad")
assert success(yes) == 8
assert success(no) == 0
assert failure(yes) == "ok"
assert failure(no) == "bad"
assert present(7) == 8
assert present(null) == 0
assert choose(yes) == Ok(7)
assert choose(no) == Ok(0)
print "matched"
