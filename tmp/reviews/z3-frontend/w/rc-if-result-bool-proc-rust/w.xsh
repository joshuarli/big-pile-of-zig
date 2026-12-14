proc ready() -> Result[Bool] { Ok(false) }
proc f() -> Result[Unit] {
  if ready() { print "yes" } else { print "no" }
  Ok()
}
f()?
