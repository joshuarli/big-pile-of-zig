proc ready() [error] -> Result[Bool] { Ok(true) }
proc check() [error] -> Result[Unit] {
  if ! ready() { print "no" }
  Ok()
}
check()?
print "done"
