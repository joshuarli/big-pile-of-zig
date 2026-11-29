pure step() -> Result[Unit] {
  Ok()
}
proc go() [error] -> Result[Unit] {
  step()?
}
go()
print "continued"
