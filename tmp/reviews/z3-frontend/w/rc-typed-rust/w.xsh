error E = Bad
pure ready() -> Result[Bool, E] { Ok(true) }
proc f() -> Result[Unit] {
  if ready() { print "yes" }
  Ok()
}
f()?
