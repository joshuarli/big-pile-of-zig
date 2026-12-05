proc check(x: Int) -> Result[Unit, AssertionError] {
  assert x > 0
}
proc wrap() -> Result[Unit, AssertionError] {
  check(1)?
  check(-1)?
  print "unreachable"
}
let r = wrap()
match r {
  Ok(_) => print "ok"
  Err(e) => print "err $e.message"
}
wrap()?
