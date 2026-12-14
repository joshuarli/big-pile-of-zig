proc ready() -> Result[Bool] { Ok(true) }
proc f() -> Result[Unit] {
  if ready() && true { print "yes" }
  Ok()
}
f()?
