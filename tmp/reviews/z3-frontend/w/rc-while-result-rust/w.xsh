var n = 0
proc more() -> Result[Bool] { Ok(false) }
proc f() -> Result[Unit] {
  while more() { print "x" }
  Ok()
}
f()?
print "done"
