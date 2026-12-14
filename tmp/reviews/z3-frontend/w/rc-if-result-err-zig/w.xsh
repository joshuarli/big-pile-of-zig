proc ready() -> Result[Bool] { fail "boom" }
proc f() -> Result[Unit] {
  if ready() { print "yes" } else { print "no" }
  Ok()
}
f()?
